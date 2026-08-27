# Grabador de Llamadas

App de barra de menú para macOS que graba **el audio de cualquier llamada** —
Discord, FaceTime, Meet, Zoom, o una llamada del iPhone atendida en la Mac — y al
terminar te deja la transcripción y un resumen con las decisiones y los pendientes.

No hace falta que la app de la llamada lo permita: captura lo que suena en la Mac,
así que funciona con todas por igual.

## Captura rápida

**⌥⌘C** congela la pantalla, abre una ventanita para dictar o escribir dos palabras, y eso
entra al Tablero del cockpit **cero-ops** como pendiente sin dueño, con la captura adjunta.
Sirve para cuando arreglando una cosa aparece otra y anotarla cuesta más que la nota.

- Arrancá la frase con el proyecto — `ops`, `arq`, `platform` o `app` — y el cockpit lo
  resuelve solo, sin dejar la palabra en el título.
- **⌘R** dicta (mismo whisper local que las llamadas), **Enter** manda, **Escape** descarta.
- Si no hay internet la nota queda guardada y se sube sola. El menú dice cuántas faltan.

Necesita `CERO_OPS_URL` en el config y el `CERO_CAPTURAS_TOKEN`, que **va al Keychain**, no a
un archivo: ícono ∿ → *Configurar el token de capturas…*. La instalación paso a paso está en
[`INSTALAR.md`](INSTALAR.md), escrita para que se la puedas dar a leer a Claude Code.

## Qué te queda después de cada llamada

En `~/Documents/Grabaciones de llamadas/2026-08-19 21-30/`:

| Archivo | Qué es |
|---|---|
| `resumen.md` | Decisiones, pendientes y dudas sin resolver. Se abre solo al terminar. |
| `transcripcion.md` | La charla completa, con marcas de tiempo y quién dijo cada cosa. |
| `llamada.m4a` | El audio mezclado, para escuchar. |
| `llamada.mp4` | Sólo si grabaste la pantalla: video + audio. |
| `sistema.m4a` / `mic.m4a` | Las pistas por separado, por si querés escuchar sólo una. |

El micrófono y el audio del sistema se graban **en pistas separadas**. Por eso la
transcripción distingue entre lo que dijiste vos y lo que dijeron los demás, en vez de
ser un bloque de texto sin dueño.

## Instalación

```bash
cd ~/Documents/grabador-llamadas && ./Scripts/instalar.sh && ./Scripts/build.sh
```

`instalar.sh` revisa que la Mac cumpla los requisitos, baja whisper y el modelo en español
(1,5 GB, una sola vez) y te pregunta cómo querés que se etiquete tu voz en las
transcripciones. `build.sh` compila y deja la app en `/Applications`.

### Requisitos

| Qué | Por qué |
|---|---|
| macOS 15 (Sequoia) o superior | La captura de micrófono por ScreenCaptureKit no existe antes |
| Herramientas de línea de comandos de Xcode | Para compilar. Se instalan con `xcode-select --install` |
| Homebrew | Para ffmpeg y whisper. Está en [brew.sh](https://brew.sh) |
| Claude Code *(opcional)* | Sin esto hay transcripción pero no resumen automático |

`instalar.sh` chequea los tres primeros y te dice exactamente qué falta antes de bajar nada.

### Instalarlo en otra Mac

Copiá la carpeta del proyecto (sin `.build/`) y corré los dos scripts de arriba. Cada
persona necesita su propia instalación: el modelo de whisper y los permisos son por máquina.

Dos cosas a tener en cuenta:

- **La firma.** Si en esa Mac no hay un certificado de firma de código, `build.sh` firma
  ad-hoc y lo avisa. Funciona igual, pero los permisos de macOS se resetean cada vez que
  recompiles. Instalá una sola vez y listo, o conseguite un certificado (Xcode → Settings →
  Accounts alcanza con un Apple ID gratis).
- **El identificador** de la app sigue siendo `com.facu.grabador-llamadas`. Es cosmético y
  cada Mac lleva sus propios permisos, así que no hace falta cambiarlo — y cambiarlo obliga
  a reconceder los permisos.

### Subir las reuniones al cockpit

Si completás estas dos líneas en el mismo archivo de config, cada reunión se sube sola
al cockpit **cero-ops** apenas termina de transcribirse, y aparece en la pestaña
**Transcripts** con los pendientes tildables:

```sh
CERO_OPS_URL="https://…"          # la URL del cockpit
CERO_REUNIONES_TOKEN="…"          # el mismo valor que CERO_REUNIONES_TOKEN en el cockpit
```

Si ya tenías grabaciones hechas **antes** de configurar el cockpit, subilas sin volver a
transcribirlas:

```bash
Scripts/procesar.sh --solo-subir "~/Documents/Grabaciones de llamadas/<carpeta>"
```

Con `--titulo "..."` le forzás el título (las grabaciones viejas no traen el `#` que ahora
pide el prompt del resumen).

Es opcional y no bloquea nada: si fallan la red o el token, el resumen queda igual en tu
Mac y el script te lo avisa. Para resubir una reunión vieja alcanza con volver a correr
`Scripts/procesar.sh <carpeta>` — el cockpit deduplica por el nombre de la carpeta, así
que no se duplica.

### Tu configuración

En `~/Library/Application Support/GrabadorLlamadas/config`:

```sh
NOMBRE="Facu"                 # cómo se etiqueta tu pista en la transcripción
CONTEXTO="charlas con mis hermanos sobre un proyecto web"   # opcional
```

`CONTEXTO` se le pasa al resumen para que apunte a lo que te importa. Editalo cuando quieras;
no hace falta recompilar.

## La primera vez

1. Abrí **Grabador de Llamadas** desde Aplicaciones. Aparece un ícono de onda ∿ en la barra de arriba.
2. Clic en el ícono → **Revisar permisos…**. Te pide los dos permisos que hacen falta y te dice si falta algo más.
3. Cuando te mande a Ajustes, activá **Grabador de Llamadas** en Grabación de Pantalla.
4. **Salí de la app y volvé a abrirla** — macOS no aplica ese permiso hasta que la app reinicia.
5. Volvé a **Revisar permisos…**: si está todo en OK, ya está. A partir de acá es un clic para grabar y otro para parar.

`Revisar permisos…` te sirve también más adelante, cuando algo deje de funcionar: dice exactamente
qué falta en vez de fallar en silencio.

> macOS pide el permiso de Grabación de Pantalla incluso si sólo vas a grabar audio:
> es el permiso que gobierna la captura del audio del sistema. Si activás "Incluir
> pantalla", el permiso es el mismo.

Para que arranque sola: Ajustes del Sistema → General → Ítems de inicio → **+** → elegí la app.

## Cómo grabar cada tipo de llamada

- **Discord, Meet, Zoom, cualquier cosa en el navegador** — nada especial, grabá y listo.
- **FaceTime** — atendelo en la Mac en vez del celu.
- **Llamada telefónica del iPhone** — activá *Llamadas desde el iPhone* (Ajustes → FaceTime en el iPhone,
  y en la Mac FaceTime → Ajustes → "Llamadas desde el iPhone"). Atendés en la Mac y se graba igual que el resto.

En el iPhone directamente no se puede: iOS bloquea a nivel sistema que cualquier app de
terceros grabe el audio de una llamada o de FaceTime. No es una limitación de esta app.

## Detalles que conviene saber

**Avisá que estás grabando.** En varios estados de EE.UU. hace falta el consentimiento de
todos los que están en la llamada, no sólo el tuyo.

**Sin micrófono conectado se graba a medias.** Si no hay ninguna entrada de audio (pasa
con la Mac mini, que no trae micrófono, o si se desconectan los AirPods), se graba lo que
dicen los demás pero no tu voz. La app te avisa antes de empezar y te deja seguir igual.

**Cada vez que recompiles**, macOS puede volver a pedirte el permiso de Grabación de
Pantalla: la firma cambia con cada build y el sistema la trata como una app nueva.

**El post-proceso tarda** más o menos un cuarto de lo que duró la llamada. Una llamada de
40 minutos tarda unos 10 en transcribirse. Mientras tanto el ícono queda con puntos
suspensivos y podés seguir usando la Mac.

## Desde la terminal

También graba sin interfaz, por si querés scriptearlo:

```bash
"/Applications/Grabador de Llamadas.app/Contents/MacOS/GrabadorLlamadas" --grabar 300 --pantalla
```

`--grabar <segundos>`, `--pantalla` para incluir video, `--salida <carpeta>` para elegir
dónde, `--incluir-propio-audio` para no excluir el audio del propio proceso (sirve para
diagnosticar). En este modo no corre el post-proceso; para eso:

```bash
~/Documents/grabador-llamadas/Scripts/procesar.sh "<carpeta de la grabación>"
```

## Cómo está armado

- `Sources/GrabadorLlamadas/Recorder.swift` — captura con ScreenCaptureKit. Las dos pistas
  de audio comparten el tiempo cero, y el desfase real de arranque de cada una se guarda en
  `tiempos.json` porque AVAssetWriter no lo conserva como silencio.
- `Sources/GrabadorLlamadas/AppDelegate.swift` — la barra de menú.
- `Scripts/procesar.sh` — repone los desfases con `adelay`, mezcla, transcribe cada pista y resume.
- `Sources/GrabadorLlamadas/Diagnostico.swift` — el chequeo de permisos y dependencias.
- `Scripts/unir_transcripciones.py` — intercala las dos transcripciones por tiempo.

Los permisos se evalúan contra el *proceso responsable*: corrido desde una terminal el
chequeo hereda los permisos de ésta y da falsos positivos. El que vale es el de la app
abierta desde el Finder.

La transcripción corre local con whisper.cpp; el resumen usa el CLI de `claude`. El audio
de tus llamadas no sale de tu Mac salvo en ese último paso, que manda sólo el texto.
