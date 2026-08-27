# Captura rápida — el lado Mac

Fecha: 2026-08-27
Contraparte: `mateofuensalida/cero-ops`, `docs/superpowers/specs/2026-08-26-captura-rapida-design.md`

## Qué se construye

El contrato del server está cerrado, mergeado y en producción. Este documento
diseña la otra mitad: apretar ⌥⌘C, que la pantalla quede congelada, decir dos
palabras, y que eso entre al Tablero como pendiente sin dueño.

**No entra:** dibujar sobre la captura, elegir una región, editar o cerrar el
pendiente desde la Mac, ver el Tablero desde la app.

## El recorrido, con los tiempos reales

1. ⌥⌘C (o el ítem **Captura rápida** del menú ∿).
2. `screencapture` congela la pantalla donde está el puntero. **Esto pasa antes
   que cualquier cosa visible.** Si primero se activara la app, la ventanita
   saldría en la foto.
3. Aparece un panel chico: miniatura, campo de texto, botón de grabar,
   desplegable de proyecto.
4. Si dicta: click o **⌘R** arranca, otro corta. Al cortar, whisper transcribe
   **en la Mac** y el texto cae en el campo, editable.
5. Enter manda. Escape descarta y borra el PNG.
6. El panel se cierra al mandar; el POST sigue en background.

## Decisiones

### Todo en Swift, sin script nuevo

`procesar.sh` existe porque el post-proceso de una llamada es una tubería de
ffmpeg de dos minutos que conviene poder correr a mano sobre una carpeta. La
captura rápida es lo contrario: cuatro pasos cortos donde la latencia es el
producto. Un salto a `/bin/zsh` por paso no compra nada y complica pasarle el
token al subproceso sin que quede en el entorno ni en `ps`.

Entonces: `CapturaRapida.swift` orquesta todo. `screencapture` y `whisper-cli`
se lanzan como `Process` (igual que hoy se lanza `procesar.sh`), el POST va con
`URLSession`, el token sale del Keychain con `SecItemCopyMatching`.

### La transcripción pasa antes de mandar, no después

El spec del server lo justifica y vale repetirlo acá: el desplegable de proyecto
sirve para corregir lo que whisper entendió mal, y va a entender mal, porque
"arq" y "platform" no son palabras del diccionario. Si mandás primero y
transcribís después, el desplegable queda ciego.

Costo: ~1-2 segundos de whisper turbo sobre 10 segundos de audio. Si en la
práctica resulta peor, la salida es un modelo chico sólo para dictado, no
cambiar el flujo.

### Grabar durante una llamada: la foto sí, el dictado no

El micrófono está tomado por el `SCStream` de `Recorder`. macOS deja que dos
clientes lean la misma entrada, pero no está probado y el momento de probarlo
sería en medio de una llamada que se está grabando. `screencapture` y `SCStream`
sí conviven sin problema — son dos consumidores del mismo permiso, no del mismo
dispositivo.

Con una llamada en curso, el botón de grabar aparece deshabilitado con el
motivo escrito ("el micrófono está en la llamada"). El texto se escribe a mano.

### Si el POST falla, la nota no se pierde

Es el punto entero de esto. La captura se escribe primero en
`~/Library/Application Support/GrabadorLlamadas/capturas-pendientes/<id>/`
(el PNG, el m4a si hay, y un `captura.json` con texto, proyecto, autor y
`capturado_en`), y recién después sale el POST. Si entra, se borra la carpeta.
Si no, queda y se reintenta al abrir la app y cada 5 minutos mientras esté
abierta.

Reintentar es gratis porque `id_externo` deduplica del lado del server: el mismo
UUID mandado tres veces es un pendiente, no tres.

El ítem de menú muestra el pendiente cuando hay ("Captura rápida (2 sin subir)")
para que el estado no sea invisible.

### Después de subir bien, el material se borra

Una captura de pantalla muestra lo que había en pantalla, que puede ser
cualquier cosa. El bucket de cero-ops es privado y con URLs firmadas; una
carpeta de PNGs sueltos en `~/Documents` no tiene nada de eso. El cockpit es la
fuente de verdad.

### El atajo va por Carbon, y no es un capricho

`NSEvent.addGlobalMonitorForEvents` necesita permiso de Monitoreo de Entrada:
un cuarto permiso TCC, para una app que ya pide dos y cuya falla número uno de
instalación es que alguien no tildó una casilla. `RegisterEventHotKey` (Carbon,
`Sources/GrabadorLlamadas/AtajoGlobal.swift`) registra la combinación con el
WindowServer sin pedir nada. Está deprecado desde hace una década y sigue
siendo la única forma de hacer esto sin TCC.

⌥⌘C está libre en macOS y no se confunde con ⇧⌘3/4/5, las capturas nativas.

### Con dos monitores se captura la pantalla del puntero, con `-R`

`screencapture -D` numera displays por su orden en el sistema, que no es el
orden de `NSScreen.screens` ni hay garantía de que lo sea. En vez de adivinar el
mapeo, se calcula el rectángulo de la pantalla que contiene a
`NSEvent.mouseLocation`, se lo pasa a coordenadas de origen arriba-izquierda
(que es lo que `screencapture` espera) y se captura con
`-x -t png -R x,y,w,h`.

**Esto es lo primero que hay que verificar al implementar**, con el monitor
secundario a la izquierda del principal, donde las x son negativas.

## El token

`CERO_CAPTURAS_TOKEN` va al Keychain. Nunca al repo, y tampoco al `config`, que
es un archivo de texto plano al lado de las transcripciones.

**Lo escribe la app, no el `security` CLI.** Si el ítem lo crea `security`, su
ACL sólo habilita a `security`, y la app se come un diálogo de llavero cada vez
que quiere leerlo. Creado con `SecItemAdd` desde el propio binario, la app es
dueña del ítem y lee sin preguntar nada.

Dos caminos para cargarlo, los dos sin que el token toque el historial del shell:

- **Menú → "Configurar el token de capturas…"**: un `NSSecureTextField` donde la
  persona pega el token. Es el camino para Mateo y Joaco.
- **`GrabadorLlamadas --guardar-token`**, que lee de stdin. Para poder hacer
  `printf '%s' "$T" | .../GrabadorLlamadas --guardar-token` sin que el token
  aparezca en `ps`.

Atributos: `kSecClassGenericPassword`, servicio `cero-capturas`, cuenta `$USER`,
`kSecAttrAccessibleWhenUnlocked`.

**Advertencia para INSTALAR.md:** en una Mac sin certificado de firma, la app se
firma ad-hoc y su identidad es el hash del binario. Después de un rebuild, el
ítem del Keychain queda a nombre de una identidad que ya no existe y macOS
pregunta una vez: hay que darle **Permitir siempre**. Con un certificado Apple
Development esto no pasa nunca, porque el requisito queda atado al Team ID.

La URL sale de `CERO_OPS_URL`, que ya está en el `config` para las reuniones. Un
solo lugar donde apunta el cockpit.

## El autor

`autor` es `mateo`, `joaco` o `facu`. Sale de una línea `AUTOR=` nueva en el
`config`, que `instalar.sh` pregunta. Si falta, se deriva de `NOMBRE`
(minúsculas, sin acentos) y se valida contra los tres; si tampoco da, el campo
se omite y el pendiente entra sin autor. Nunca se manda un valor inventado: el
server tiene un check en esa columna y una nota rechazada por el nombre del
autor sería el peor de los dos resultados.

## El panel

`NSPanel` flotante, no una ventana normal: no aparece en Mission Control ni roba
el lugar de nada. Como la app corre con `.accessory`, hay que llamar a
`NSApp.activate(ignoringOtherApps: true)` para que el teclado vaya al campo de
texto — después de la captura, nunca antes.

- Miniatura de la captura, ~240px de ancho. Click abre el PNG en Vista Previa.
- `NSTextView` en un scroll, no `NSTextField`: lo dictado puede ser un párrafo.
- Botón de grabar con el tiempo corriendo en el título. El atajo es **⌘R** y no la
  barra espaciadora, como se había pensado: el foco arranca en el campo de texto,
  donde la barra escribe un espacio.
- `NSPopUpButton` con **Automático** (default, no manda `proyecto`),
  cero-platform, cero-arq, cero-ops, cero-app, general.
- Enter manda. Enter grabando corta, transcribe y manda. Escape descarta.

Una pantalla 5K en PNG se acerca al tope de 20 MB por adjunto del contrato: por
encima de 8 MB la imagen se re-encodea a JPEG, que también está en la whitelist de
mimes. El audio se graba con `AVAudioRecorder` directo a m4a AAC mono — que es lo que
se sube, `audio/mp4` está en la whitelist del contrato. Para whisper se saca un
WAV 16k mono con ffmpeg y se borra enseguida, igual que hace `procesar.sh`.

## No romper la grabación de llamadas

Es el requisito de más arriba, así que se cumple por construcción y no por
cuidado:

- **Código nuevo al lado del viejo.** `Recorder.swift` no se toca. `procesar.sh`
  no se toca. `AppDelegate` suma un ítem de menú, el registro del atajo y
  `private let captura = CapturaRapida()`.
- **Máquina de estados aparte.** El enum `Estado` de `AppDelegate` maneja el
  ícono ∿ / grabando / procesando de las llamadas. La captura rápida **no lo
  toca**: si lo tocara, sacar una foto durante una llamada apagaría el punto
  rojo. Su estado vive adentro de `CapturaRapida`.
- **Ningún permiso nuevo.** Micrófono y Grabación de Pantalla son exactamente
  los dos que la app ya pide. `screencapture` cae bajo el mismo
  `kTCCServiceScreenCapture` que `SCStream`.
- **Ningún recurso nuevo en el bundle**, así que `build.sh` sólo cambia si hace
  falta, y `CFBundleIdentifier` no se toca — cambiarlo obliga a reconceder todo.

## Verificación, para que la pueda correr un agente

`GrabadorLlamadas --capturar --texto "..." [--sin-mandar]` hace el recorrido
completo sin UI: captura, arma el body y postea. Con `--sin-mandar` imprime lo
que hubiera mandado y no toca la red — sirve para probar la captura y el armado
sin escribir en el Tablero.

Sin `--sin-mandar` **entra de verdad al Tablero**, que es lo único que prueba
que el token sirve. INSTALAR.md manda un texto que se reconoce
("ops prueba de instalación de la captura rápida") y le avisa a la persona que
la tilde como hecha.

`Diagnostico.swift` suma una línea al chequeo del paso 5 — ffmpeg, whisper-cli y el
modelo ya estaban. La línea "Captura rápida" es **opcional**: sin `CERO_OPS_URL` ni
token da OK ("sin configurar"), para no romper el chequeo de quien sólo graba
llamadas. Configurada a medias (uno sí y el otro no) sí da FALTA, porque ahí hay
algo roto de verdad.

Igual que el chequeo de permisos, esto se corre con `open --args`, no ejecutando
el binario: lanzado desde una terminal hereda los permisos de la terminal y da
falsos positivos.

## Lo que hay que escribir

| archivo | qué |
|---|---|
| `Sources/GrabadorLlamadas/CapturaRapida.swift` | nuevo — captura, cola, transcripción y POST; también `Config` |
| `Sources/GrabadorLlamadas/PanelCaptura.swift` | nuevo — la ventanita |
| `Sources/GrabadorLlamadas/AtajoGlobal.swift` | nuevo — `RegisterEventHotKey` para ⌥⌘C |
| `Sources/GrabadorLlamadas/Llavero.swift` | nuevo — leer y guardar el token |
| `Sources/GrabadorLlamadas/AppDelegate.swift` | ítem de menú, registro del atajo, "Configurar el token…" |
| `Sources/GrabadorLlamadas/main.swift` | `--guardar-token`, `--capturar` |
| `Sources/GrabadorLlamadas/Diagnostico.swift` | ffmpeg, whisper, token |
| `Scripts/instalar.sh` | preguntar `AUTOR` y ofrecer cargar el token |
| `INSTALAR.md` | nuevo — la instalación escrita para que la lea un agente |
| `CLAUDE.md` | la captura rápida en "Cómo está armado" y en las fallas conocidas |

## Riesgos

| qué | por qué duele | qué se hace |
|---|---|---|
| `-R` con monitores en posiciones raras | la captura sale corrida o negra | primer paso de la implementación, probado con el secundario a la izquierda |
| whisper tarda más de lo pensado | el dictado deja de sentirse instantáneo | se mide; la salida es un modelo chico para dictado, no cambiar el flujo |
| ⌥⌘C ocupado por otra app | el atajo no hace nada y parece roto | `RegisterEventHotKey` devuelve error si ya está tomado, pero **no dice quién la tiene**: el aviso va en el título del ítem del menú ("⌥⌘C ocupado"), no en una alerta — una alerta en cada arranque sería peor que el problema |
| Rebuild ad-hoc y el diálogo del llavero | parece que se perdió el token | INSTALAR.md lo dice con todas las letras: **Permitir siempre** |
| Captura con algo sensible en pantalla | queda en el bucket | ya mitigado del lado server (bucket privado, URLs firmadas); del lado Mac, Escape descarta antes de mandar |
