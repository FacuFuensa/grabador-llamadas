#!/usr/bin/env python3
"""Une las transcripciones de las dos pistas en un solo texto ordenado por tiempo.

mic.json     -> lo que dijiste vos
sistema.json -> lo que dijeron los demás

Como las dos pistas arrancan en el mismo instante (los AVAssetWriter comparten
el tiempo cero), los offsets de whisper son directamente comparables.
"""
import json
import os
import sys


def cargar(ruta, quien):
    if not os.path.exists(ruta):
        return []
    with open(ruta, encoding="utf-8") as f:
        datos = json.load(f)
    segmentos = []
    for s in datos.get("transcription", []):
        texto = (s.get("text") or "").strip()
        if not texto:
            continue
        # whisper marca los silencios con estas etiquetas; no aportan nada.
        if texto.startswith("[") and texto.endswith("]"):
            continue
        if texto in {"(música)", "(music)", "(silencio)", "*", "..."}:
            continue
        segmentos.append({
            "desde": int(s.get("offsets", {}).get("from", 0)),
            "hasta": int(s.get("offsets", {}).get("to", 0)),
            "quien": quien,
            "texto": texto,
        })
    return segmentos


def reloj(ms):
    total = ms // 1000
    return "%02d:%02d:%02d" % (total // 3600, (total % 3600) // 60, total % 60)


def main():
    carpeta = sys.argv[1]
    # Quién es el dueño del micrófono. Se pasa desde procesar.sh; "Vos" si no se define.
    yo = sys.argv[2] if len(sys.argv) > 2 and sys.argv[2].strip() else "Vos"
    salida = os.path.join(carpeta, "transcripcion.md")

    segmentos = (cargar(os.path.join(carpeta, "mic.json"), yo)
                 + cargar(os.path.join(carpeta, "sistema.json"), "Ellos"))
    segmentos.sort(key=lambda s: (s["desde"], s["quien"]))

    if not segmentos:
        with open(salida, "w", encoding="utf-8") as f:
            f.write("# Transcripción\n\n_No se detectó voz en la grabación._\n")
        print("aviso: no se detectó voz")
        return 0

    # Juntamos segmentos seguidos del mismo hablante para que se lea como una charla
    # y no como una lista de subtítulos.
    TOPE_BLOQUE_MS = 30000  # cortamos cada 30s para que las marcas de tiempo sigan sirviendo
    bloques = []
    for s in segmentos:
        ult = bloques[-1] if bloques else None
        sigue = (ult is not None
                 and ult["quien"] == s["quien"]
                 and s["desde"] - ult["hasta"] < 2000
                 and s["hasta"] - ult["desde"] < TOPE_BLOQUE_MS)
        if sigue:
            # whisper corta los segmentos sin puntuación final; sin esto el texto se pega
            # en una sola frase larga y el resumen la lee peor.
            union = " " if ult["texto"][-1] in ".,;:!?…" else ". "
            ult["texto"] += union + s["texto"]
            ult["hasta"] = s["hasta"]
        else:
            bloques.append(dict(s))

    nombre = os.path.basename(os.path.abspath(carpeta))
    with open(salida, "w", encoding="utf-8") as f:
        f.write("# Transcripción — %s\n\n" % nombre)
        f.write("_«%s» es tu micrófono; «Ellos» es todo lo que sonó en la Mac._\n\n" % yo)
        for b in bloques:
            f.write("**[%s] %s:** %s\n\n" % (reloj(b["desde"]), b["quien"], b["texto"]))

    print("transcripcion.md: %d bloques" % len(bloques))
    return 0


if __name__ == "__main__":
    sys.exit(main())
