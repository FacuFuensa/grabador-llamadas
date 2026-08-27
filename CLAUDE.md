# Grabador de Llamadas

App de barra de menú para macOS que graba el audio de cualquier llamada (Discord, FaceTime,
Meet, Zoom, o una llamada de iPhone atendida en la Mac), la transcribe localmente con
whisper.cpp y la resume con el CLI de `claude`.

También tiene **captura rápida**: ⌥⌘C congela la pantalla, se abre una ventanita para dictar
o escribir dos palabras, y eso entra al Tablero del cockpit cero-ops como pendiente sin
dueño. Si te piden instalar *eso*, el documento es **`INSTALAR.md`**, no éste.

---

# INSTRUCCIONES PARA CLAUDE

Si quien te habla te pide instalar, configurar o probar esto: **hacelo vos**. No le pases
una lista de comandos para que copie y pegue. Corré vos los comandos, contale en una línea
qué estás haciendo en cada paso, y pedile intervención SÓLO en los tres puntos marcados
abajo como "requiere a la persona".

Hablale en español rioplatense, en segunda persona.

## Paso 1 — Verificar la Mac antes de bajar nada

```bash
sw_vers -productVersion && uname -m && command -v swift brew
```

- **macOS debe ser 15 o superior.** Si es 14 o anterior, **pará acá y decíselo**: la app usa
  `SCStreamConfiguration.captureMicrophone`, que no existe antes de macOS 15. En una Mac más
  vieja grabaría a los demás pero no la voz de quien graba. No sigas con la instalación;
  ofrecele avisarle a Facu para que agregue una captura de micrófono aparte con AVAudioEngine.
- **Si falta `swift`**: hace falta correr `xcode-select --install`. Es un instalador gráfico
  — *requiere a la persona*. Decíselo, esperá a que termine y seguí.
- **Si falta `brew`**: hay que instalar Homebrew desde https://brew.sh. Pide contraseña de
  administrador — *requiere a la persona*. No intentes instalarlo vos.

## Paso 2 — Instalar dependencias

```bash
./Scripts/instalar.sh
```

Baja ffmpeg, whisper-cpp y el modelo en español (1,6 GB — avisale que tarda). Al final pide
dos datos para `~/Library/Application Support/GrabadorLlamadas/config`:

- `NOMBRE`: cómo etiquetar su voz en las transcripciones. Preguntáselo.
- `CONTEXTO`: de qué suelen ser sus llamadas. Es opcional pero mejora bastante los resúmenes;
  preguntáselo también.

Si el script corre sin terminal interactiva, escribí vos el archivo con los valores que te dé.

Si avisa que no encuentra el CLI de `claude`: la app igual funciona, pero da transcripción sin
resumen. Decíselo y seguí.

## Paso 3 — Compilar

```bash
./Scripts/build.sh
```

Deja `/Applications/Grabador de Llamadas.app`. Mirá lo que imprime sobre la firma:

- **"firmando con: Apple Development…"** — perfecto, los permisos van a sobrevivir a futuras
  recompilaciones.
- **"firmando ad-hoc"** — funciona igual, pero avisale: si alguna vez recompila, va a tener
  que volver a conceder los permisos de macOS. Si le molesta, con un Apple ID gratis en
  Xcode → Settings → Accounts consigue un certificado y deja de pasar.

## Paso 4 — Permisos (*requiere a la persona*)

Vos **no podés** conceder permisos de TCC. macOS no lo permite por diseño y está bien que así sea.

```bash
open -a "/Applications/Grabador de Llamadas.app"
```

Pedile que haga esto, en este orden exacto:

1. Clic en el ícono **∿** de la barra de menú → **Revisar permisos…**
2. Aceptar el permiso de micrófono, y en Ajustes activar **Grabador de Llamadas** en
   Grabación de Pantalla.
3. **Salir de la app y volver a abrirla.** macOS no aplica el permiso de pantalla hasta que
   la app reinicia. Este paso se saltea siempre y es la causa número uno de que después "no
   funcione".

## Paso 5 — Verificar

```bash
pkill -f GrabadorLlamadas
rm -f "$HOME/Library/Application Support/GrabadorLlamadas/chequeo.txt"
open -n -W -a "/Applications/Grabador de Llamadas.app" --args --chequear
cat "$HOME/Library/Application Support/GrabadorLlamadas/chequeo.txt"
```

El `-W` hace que `open` no vuelva hasta que la app termina, así el archivo ya está escrito
cuando lo leés. No metas un `sleep`: además de frágil, muchos entornos lo bloquean.

Tiene que dar todo OK. **Importante:** corré el chequeo con `open`, no ejecutando el binario
desde la terminal. Los permisos de macOS se evalúan contra el *proceso responsable*: lanzado
desde una terminal hereda los permisos de ésta y te da falsos positivos.

## Paso 6 — Prueba real

Avisale primero que va a escuchar una voz de prueba por los parlantes o auriculares.

```bash
rm -rf /tmp/prueba-grabador && mkdir -p /tmp/prueba-grabador
( sleep 4; say -v "Mónica" "Prueba del grabador. Hay que arreglar el login antes del domingo." ) &
open -n -W -a "/Applications/Grabador de Llamadas.app" --args --grabar 15 --salida /tmp/prueba-grabador
wait
ls -la /tmp/prueba-grabador/
```

Otra vez `-W`: bloquea los 15 segundos que dura la grabación mientras el `say` suena en
segundo plano, y cuando vuelve los archivos ya están cerrados.

Tienen que aparecer `sistema.m4a` y `mic.m4a` con tamaño distinto de cero. Verificá que
tengan audio real y no silencio:

```bash
for f in /tmp/prueba-grabador/*.m4a; do
  echo "$f $(ffmpeg -v info -i "$f" -af volumedetect -f null /dev/null 2>&1 | grep mean_volume)"
done
```

Un `mean_volume` cerca de -91 dB es silencio. Después corré el post-proceso completo y
mostrale el `resumen.md` que sale:

```bash
"/Applications/Grabador de Llamadas.app/Contents/Resources/procesar.sh" /tmp/prueba-grabador
cat /tmp/prueba-grabador/resumen.md
```

Cuando termine, borrá `/tmp/prueba-grabador`.

## Paso 7 — Cockpit (opcional)

Si la persona usa el cockpit **cero-ops**, preguntale si quiere que sus reuniones se
suban solas ahí. Se agregan dos líneas a `~/Library/Application Support/GrabadorLlamadas/config`:

```sh
CERO_OPS_URL="https://…"
CERO_REUNIONES_TOKEN="…"
```

El token es el mismo `CERO_REUNIONES_TOKEN` que tiene configurado el cockpit — se lo
tiene que pasar quien lo administra, vos no lo podés generar. Sin esas dos líneas todo
funciona igual, sólo que las reuniones quedan únicamente en su Mac.

Para probar que quedó bien, corré `Scripts/procesar.sh` sobre una grabación ya hecha y
fijate que imprima `--- cockpit: 200`. La subida es idempotente: deduplica por el nombre
de la carpeta, así que reprocesar no duplica la reunión.

## Paso 8 — Captura rápida (opcional)

Necesita `CERO_OPS_URL` en el config (paso 2) y el `CERO_CAPTURAS_TOKEN`, que es **distinto**
del de reuniones y lo pasa Facu. El token va al Keychain, nunca a un
archivo: ícono ∿ → **Configurar el token de capturas…** y se pega ahí.

Para verificar de punta a punta — esto manda un pendiente de verdad al Tablero, que es lo
único que prueba que el token sirve:

```bash
open -n -W -a "/Applications/Grabador de Llamadas.app" --args \
  --capturar --texto "ops prueba de la captura rápida"
cat "$HOME/Library/Application Support/GrabadorLlamadas/ultima-captura.txt"
```

Con `--sin-mandar` hace todo menos el POST y descarta el material. El paso a paso completo,
con los puntos que requieren a la persona, está en `INSTALAR.md`.

## Fallas conocidas

Todas estas ya pasaron y se resolvieron; no las vuelvas a diagnosticar desde cero.

**`mic.m4a` queda en 0 bytes o no aparece.** Casi siempre no hay entrada de audio conectada:
las Mac mini no traen micrófono incorporado. Verificá con el paso 5 (la línea "Micrófono
conectado"). Si dice que no hay, que conecte auriculares y listo — no es un bug del código.

**El chequeo dice que falta el permiso de pantalla y la persona jura que lo dio.** Pasa cuando
cambió la firma de la app: macOS la trata como una entidad nueva y quedan entradas viejas en
la lista de Ajustes, así que activó la equivocada. Se arregla con:

```bash
tccutil reset ScreenCapture com.facu.grabador-llamadas
```

Después repetí el paso 4. El reset deja el permiso en "sin decidir", que es lo que hace que
macOS vuelva a mostrar el diálogo nativo en vez de ignorar el pedido en silencio.

**Hay transcripción pero no resumen.** No encuentra el CLI de `claude`. La app corre con un
PATH mínimo; `procesar.sh` ya lo busca bajo `~/.nvm`, `~/.local/bin`, `~/.claude/local` y las
rutas de Homebrew. Si está instalado en otro lado, agregá esa ruta a `buscar_claude()` en
`Scripts/procesar.sh`.

**El audio del sistema sale en silencio al probar con `say`.** Si lanzás el binario desde la
misma terminal que corre el `say`, comparten proceso responsable y `excludesCurrentProcessAudio`
descarta ese audio. Por eso el paso 6 usa `open`. Para diagnosticar existe el flag
`--incluir-propio-audio`.

**La captura rápida sale en negro o falla.** Es el permiso de Grabación de Pantalla — el
mismo que usa la grabación de llamadas, así que si las llamadas andan, esto también. Si no,
mirá dos párrafos más arriba.

**El menú dice "⌥⌘C ocupado".** Otra app registró esa combinación antes.
`RegisterEventHotKey` falla pero no dice cuál, así que no hay nada que diagnosticar: el ítem
del menú sigue funcionando. Suele ser un lanzador tipo Raycast o Alfred.

**macOS pregunta por el llavero después de recompilar.** Sólo pasa con firma ad-hoc: el ítem
del Keychain quedó atado al hash del binario viejo. "Permitir siempre" y listo. Con un
certificado Apple Development no pasa nunca.

**El video dura menos que el audio.** Los frames sin cambios se descartan a propósito; el
código repone el último frame al cerrar para emparejar las duraciones. Si volvés a ver esto,
mirá `estirarVideoHastaElFinal()` en `Recorder.swift`.

## Cómo está armado

- `Sources/GrabadorLlamadas/Recorder.swift` — captura con ScreenCaptureKit. El micrófono y el
  audio del sistema van a **pistas separadas** a propósito: evita el drift de mezclar dos
  relojes en vivo y permite transcribir cada una por su lado para saber quién dijo qué. Las
  dos comparten el tiempo cero, y como AVAssetWriter no conserva el hueco inicial de cada
  pista como silencio, el desfase real se guarda en `tiempos.json`.
- `Sources/GrabadorLlamadas/AppDelegate.swift` — barra de menú.
- `Sources/GrabadorLlamadas/Diagnostico.swift` — el chequeo del paso 5.
- `Scripts/procesar.sh` — repone los desfases con `adelay`, mezcla, transcribe y resume.
- `Scripts/unir_transcripciones.py` — intercala las dos transcripciones por tiempo.
- `Sources/GrabadorLlamadas/CapturaRapida.swift` — la captura rápida sin interfaz: sacar la
  foto con `screencapture`, dejar la nota en la cola, transcribir con el mismo whisper, y el
  POST a `/api/pendientes/ingest`. Acá vive también `Config`, que lee el archivo `config`.
- `Sources/GrabadorLlamadas/PanelCaptura.swift` — la ventanita.
- `Sources/GrabadorLlamadas/AtajoGlobal.swift` — ⌥⌘C con `RegisterEventHotKey`. Es Carbon y
  está deprecado; se usa igual porque es la única API de atajo global que **no** pide permiso
  de Monitoreo de Entrada, y esta app ya pide dos permisos.
- `Sources/GrabadorLlamadas/Llavero.swift` — el token en el Keychain.

**La captura rápida no toca el `Estado` del `AppDelegate`.** Ese enum maneja el ícono
∿ / grabando / procesando de las llamadas; si la captura lo usara, sacar una foto en medio de
una llamada apagaría el punto rojo. Su estado vive adentro de `CapturaRapida`.

**No cambies `CFBundleIdentifier`** (`com.facu.grabador-llamadas`) en `Scripts/build.sh`.
Es cosmético, cada Mac lleva sus propios permisos, y cambiarlo obliga a reconceder todo.
