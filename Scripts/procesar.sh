#!/bin/zsh
# Post-proceso de una grabación: alinea, mezcla, transcribe cada pista y resume.
# Uso: procesar.sh <carpeta-de-la-grabacion>
set -uo pipefail

# --solo-subir sube al cockpit una grabación YA procesada, sin volver a
# transcribirla: es lo que hace falta cuando configurás el cockpit después de
# haber grabado. --titulo fuerza el título (las grabaciones viejas no traen el
# "# " que ahora pide el prompt del resumen).
SOLO_SUBIR=0
TITULO=""
ARGS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --solo-subir) SOLO_SUBIR=1; shift ;;
    --titulo)     TITULO="${2:-}"; shift 2 ;;
    *)            ARGS+=("$1"); shift ;;
  esac
done
set -- "${ARGS[@]:-}"

CARPETA="${1:?falta la carpeta}"
cd "$CARPETA" || exit 1

SOPORTE="$HOME/Library/Application Support/GrabadorLlamadas"
# Config por persona: NOMBRE (cómo etiquetar tu pista) y CONTEXTO (de qué suelen ser
# tus llamadas, para que el resumen apunte a lo que te importa). La crea instalar.sh.
NOMBRE="Vos"
CONTEXTO=""
CERO_OPS_URL=""
CERO_REUNIONES_TOKEN=""
[[ -f "$SOPORTE/config" ]] && source "$SOPORTE/config"
# Exportadas porque el paso de subida las lee desde python (os.environ), y
# `source` deja las variables sin exportar.
export NOMBRE CONTEXTO CERO_OPS_URL CERO_REUNIONES_TOKEN

# --------------------------------------------------------------- 4. cockpit
# Sube la reunión a cero-ops para que quede en la pestaña Transcripts y los
# pendientes se puedan tildar desde ahí. Es opcional: si no está configurado,
# la grabación queda igual de completa en la carpeta.
subir_al_cockpit() {
  [[ -n "${CERO_OPS_URL:-}" && -n "${CERO_REUNIONES_TOKEN:-}" ]] || return 0
  echo "--- subiendo al cockpit"
  # La carpeta se llama "2026-08-24 21-30": de ahí salen la fecha y el id de dedup.
  CARPETA_NOMBRE=$(basename "$CARPETA")
  FECHA_ISO=$(python3 -c "
import datetime, sys, re
m = re.match(r'(\d{4})-(\d{2})-(\d{2}) (\d{2})-(\d{2})', sys.argv[1])
if m:
    print(datetime.datetime(*map(int, m.groups())).astimezone().isoformat())
else:
    print(datetime.datetime.now().astimezone().isoformat())
" "$CARPETA_NOMBRE")
  DUR=$(ffprobe -v error -show_entries format=duration -of default=nw=1:nk=1 llamada.m4a 2>/dev/null | cut -d. -f1)

  RESPUESTA=$(python3 -c "
import json, os, sys, urllib.request

def leer(nombre):
    try:
        with open(nombre, encoding='utf-8') as f: return f.read()
    except OSError:
        return None

cuerpo = json.dumps({
    'resumen_md': leer('resumen.md') or '',
    'transcripcion': leer('transcripcion.md'),
    'fecha': sys.argv[1],
    'duracion_seg': int(sys.argv[2]) if sys.argv[2].isdigit() else None,
    'owner': os.environ.get('NOMBRE') or None,
    'titulo': (os.environ.get('TITULO') or '').strip() or None,
    'id_externo': sys.argv[3],
}).encode()

req = urllib.request.Request(
    os.environ['CERO_OPS_URL'].rstrip('/') + '/api/reuniones/ingest',
    data=cuerpo, method='POST',
    headers={'Content-Type': 'application/json',
             'Authorization': 'Bearer ' + os.environ['CERO_REUNIONES_TOKEN']})
try:
    with urllib.request.urlopen(req, timeout=30) as r:
        print(r.status, r.read().decode()[:300])
except Exception as e:
    detalle = ''
    if hasattr(e, 'read'):
        try: detalle = e.read().decode()[:300]
        except Exception: pass
    print('ERROR', e, detalle)
    sys.exit(1)
" "$FECHA_ISO" "${DUR:-0}" "$CARPETA_NOMBRE" 2>&1)

  if [[ $? -eq 0 ]]; then
    echo "--- cockpit: $RESPUESTA"
  else
    # No es motivo para fallar: el resumen ya está en la carpeta y se puede
    # resubir después con este mismo script.
    echo "aviso: no se pudo subir al cockpit — $RESPUESTA"
  fi
}

if [[ "$SOLO_SUBIR" == 1 ]]; then
  # Va acá, antes de la mezcla y del whisper: re-transcribir 34 minutos de audio
  # para reenviar un resumen que ya existe tarda lo mismo que procesar de cero.
  [[ -f resumen.md ]] || { echo "ERROR: no hay resumen.md. Corré el post-proceso completo primero."; exit 1; }
  if [[ -z "${CERO_OPS_URL:-}" || -z "${CERO_REUNIONES_TOKEN:-}" ]]; then
    echo "ERROR: falta CERO_OPS_URL o CERO_REUNIONES_TOKEN en el config."
    exit 1
  fi
  export TITULO
  subir_al_cockpit
  exit $?
fi
MODELO="$SOPORTE/models/ggml-large-v3-turbo.bin"
NUCLEOS=$(sysctl -n hw.perflevel0.logicalcpu 2>/dev/null || sysctl -n hw.logicalcpu)

echo "=== $(date '+%H:%M:%S') post-proceso de $CARPETA ==="

if [[ ! -f sistema.m4a && ! -f mic.m4a ]]; then
  echo "ERROR: no hay ninguna pista de audio en la carpeta."
  exit 1
fi

# Cada pista arranca cuando su primer buffer llega, y ese hueco NO queda grabado como
# silencio dentro del m4a. tiempos.json trae el desfase real; lo reponemos con adelay
# para que la mezcla y las marcas de tiempo de la transcripción queden alineadas.
offset_ms() {
  python3 -c "
import json,sys
try:
    print(int(round(json.load(open('tiempos.json')).get(sys.argv[1], 0) * 1000)))
except Exception:
    print(0)" "$1" 2>/dev/null || echo 0
}
MS_SIS=$(offset_ms sistema)
MS_MIC=$(offset_ms mic)
MS_VID=$(offset_ms pantalla)
echo "desfases (ms) -> sistema:$MS_SIS mic:$MS_MIC pantalla:$MS_VID"

# ---------------------------------------------------------------- 1. mezcla
echo "--- mezclando pistas"
if [[ -f sistema.m4a && -f mic.m4a ]]; then
  ffmpeg -y -nostdin -loglevel error \
    -i sistema.m4a -i mic.m4a \
    -filter_complex "[0:a]adelay=${MS_SIS}:all=1[s];[1:a]adelay=${MS_MIC}:all=1[m];[s][m]amix=inputs=2:duration=longest:normalize=0,alimiter=limit=0.95[a]" \
    -map "[a]" -c:a aac -b:a 128k llamada.m4a || echo "aviso: falló la mezcla"
else
  UNICA=$([[ -f sistema.m4a ]] && echo sistema || echo mic)
  MS_UNICA=$([[ "$UNICA" == sistema ]] && echo "$MS_SIS" || echo "$MS_MIC")
  echo "aviso: sólo hay una pista ($UNICA)"
  ffmpeg -y -nostdin -loglevel error -i "$UNICA.m4a" \
    -af "adelay=${MS_UNICA}:all=1" -c:a aac -b:a 128k llamada.m4a || cp "$UNICA.m4a" llamada.m4a
fi

# Si se grabó la pantalla, le pegamos el audio ya mezclado y alineado.
if [[ -f pantalla.mov && -f llamada.m4a ]]; then
  echo "--- armando el video con audio"
  ffmpeg -y -nostdin -loglevel error \
    -itsoffset "$(python3 -c "print($MS_VID/1000)")" -i pantalla.mov -i llamada.m4a \
    -map 0:v -map 1:a -c:v copy -c:a copy llamada.mp4 \
    && rm -f pantalla.mov || echo "aviso: falló el muxeo del video"
fi

# --------------------------------------------------------- 2. transcripción
WHISPER=$(command -v whisper-cli || true)
if [[ -z "$WHISPER" || ! -f "$MODELO" ]]; then
  echo "ERROR: falta whisper-cli o el modelo. Corré Scripts/instalar.sh"
  echo "  whisper-cli: ${WHISPER:-no encontrado}"
  echo "  modelo:      $MODELO $([[ -f $MODELO ]] && echo '(ok)' || echo '(falta)')"
  exit 1
fi

for PISTA in sistema mic; do
  [[ -f "$PISTA.m4a" ]] || continue
  MS=$([[ "$PISTA" == sistema ]] && echo "$MS_SIS" || echo "$MS_MIC")
  echo "--- transcribiendo $PISTA (desfase ${MS}ms)"
  # El adelay acá es lo que hace que los tiempos de whisper sean comparables entre pistas.
  ffmpeg -y -nostdin -loglevel error -i "$PISTA.m4a" \
    -af "adelay=${MS}:all=1" -ar 16000 -ac 1 -c:a pcm_s16le "$PISTA.wav" || continue
  "$WHISPER" -m "$MODELO" -f "$PISTA.wav" -l es -oj -of "$PISTA" -np -t "$NUCLEOS" 2>&1 | tail -3
  rm -f "$PISTA.wav"
done

python3 "$(dirname "$0")/unir_transcripciones.py" "$CARPETA" "$NOMBRE" || {
  echo "ERROR: falló la unión de transcripciones"; exit 1
}
rm -f sistema.json mic.json

# -------------------------------------------------------------- 3. resumen
# La app corre con un PATH mínimo, así que `claude` no aparece si está instalado vía nvm
# o en ~/.local/bin. Lo buscamos en los lugares habituales antes de darlo por ausente.
buscar_claude() {
  command -v claude 2>/dev/null && return 0
  local c
  for c in "$HOME"/.claude/local/claude \
           "$HOME"/.local/bin/claude \
           "$HOME"/.nvm/versions/node/*/bin/claude \
           /opt/homebrew/bin/claude \
           /usr/local/bin/claude; do
    [[ -x "$c" ]] && { echo "$c"; return 0; }
  done
  return 1
}
CLAUDE=$(buscar_claude || true)
if [[ -z "$CLAUDE" ]]; then
  echo "aviso: no se encontró el CLI de claude, dejo sólo la transcripción"
  { echo "# Resumen — no generado"; echo;
    echo "No se encontró el CLI de \`claude\`, así que no hubo resumen automático.";
    echo "La transcripción completa está en \`transcripcion.md\`."; } > resumen.md
  echo "=== listo (sin resumen) ==="
  exit 0
fi

echo "--- resumiendo"
PROMPT="Abajo va la transcripción de una llamada.${CONTEXTO:+ Contexto: $CONTEXTO.} \"$NOMBRE\" es quien grabó; \"Ellos\" son los demás participantes (pueden ser varias personas en la misma pista).

Escribí en español rioplatense un resumen en Markdown con esta estructura, omitiendo las secciones que queden vacías:

# Un título de 3 a 6 palabras que diga de qué se trató la reunión

## De qué se habló
Tres o cuatro renglones, en prosa.

## Decisiones
Lo que quedó decidido, con viñetas. Sólo lo que efectivamente se cerró.

## Pendientes
Viñetas en formato \`- [ ] tarea — responsable (si se dijo)\`.

## Dudas sin resolver
Lo que quedó abierto o en discusión.

## Citas útiles
Dos o tres frases textuales que valga la pena recordar, con su marca de tiempo.

Reglas: no inventes nada que no esté en la transcripción; si algo se entendió a medias, marcalo con '(no quedó claro)'. Sé concreto y breve. Devolvé sólo el Markdown, sin preámbulo."

if "$CLAUDE" -p "$PROMPT" < transcripcion.md > resumen.tmp 2>resumen.err && [[ -s resumen.tmp ]]; then
  mv resumen.tmp resumen.md
  rm -f resumen.err
  echo "--- resumen.md listo"
else
  echo "aviso: falló el resumen automático"
  tail -5 resumen.err 2>/dev/null
  { echo "# Resumen — no generado"; echo;
    echo "El resumen automático falló, pero la transcripción completa quedó en \`transcripcion.md\`."; } > resumen.md
  rm -f resumen.tmp resumen.err
fi

export TITULO
subir_al_cockpit

echo "=== $(date '+%H:%M:%S') listo ==="
