# Instalar la captura rápida

⌥⌘C congela la pantalla, se abre una ventanita, decís dos palabras y eso entra al Tablero
del cockpit **cero-ops** como pendiente sin dueño. Es una función del Grabador de Llamadas,
la misma app de la barra de menú.

---

# INSTRUCCIONES PARA CLAUDE

Quien te habla te pidió que instales esto. **Hacelo vos**: corré los comandos, contale en
una línea qué hacés en cada paso, y pedile intervención sólo en los tres puntos marcados
como *requiere a la persona*. No le pases una lista para copiar y pegar.

Hablale en español rioplatense, en segunda persona.

**Los tres puntos que no podés resolver solo, todos juntos para que sepas qué se viene:**

1. **`xcode-select --install`** y **Homebrew**, si faltan. Son instaladores gráficos y
   piden contraseña de administrador.
2. **Los permisos de macOS.** Micrófono y **Grabación de Pantalla** son dos permisos
   distintos y el segundo se tilda a mano en Ajustes del Sistema. Vos podés abrir el panel;
   **no podés tildar la casilla**. macOS no lo permite por diseño.
3. **El token del cockpit.** Se lo pasa Facu — vos no lo podés generar. Va al Keychain,
   pegado a mano en un campo de la app.

## Paso 0 — ¿Ya tiene el Grabador instalado?

```bash
ls -d "/Applications/Grabador de Llamadas.app" 2>/dev/null && echo "ya está" || echo "instalación nueva"
```

- **Ya está** (es el caso de Facu): saltá al paso 3, recompilá, y seguí con el token. Los
  permisos ya están concedidos y no hay que tocarlos.
- **Instalación nueva** (Mateo y Joaco): seguí desde el paso 1. El Grabador entero se
  instala igual, porque la captura rápida usa su whisper, su micrófono y su permiso de
  pantalla.

## Paso 1 — Verificar la Mac y clonar

```bash
sw_vers -productVersion && uname -m && command -v swift brew git
```

**macOS tiene que ser 15 o superior.** Si es 14 o anterior, **pará acá y decíselo**: la app
usa `SCStreamConfiguration.captureMicrophone`, que no existe antes de macOS 15.

Si falta `swift` → `xcode-select --install` (*requiere a la persona*, es gráfico).
Si falta `brew` → https://brew.sh (*requiere a la persona*, pide contraseña de admin).

El repo es privado y la persona tiene que ser colaboradora:

```bash
cd ~/Documents && git clone https://github.com/FacuFuensa/grabador-llamadas.git
cd grabador-llamadas
```

Si el clone pide credenciales y falla, es que todavía no la agregaron al repo. Pará y
decíselo — no hay forma de seguir sin eso.

## Paso 2 — Dependencias

```bash
./Scripts/instalar.sh
```

Baja ffmpeg, whisper-cpp y el modelo en español (1,6 GB — avisale que tarda). Al final pide
cuatro datos para `~/Library/Application Support/GrabadorLlamadas/config`. Preguntáselos:

- `NOMBRE`: cómo etiquetar su voz en las transcripciones.
- `CONTEXTO`: de qué suelen ser sus llamadas. Opcional, mejora los resúmenes.
- `CERO_OPS_URL`: **`https://ops.ceroplatform.com`**. Sin esto la captura rápida no tiene a
  dónde mandar nada.
- `AUTOR`: `mateo`, `joaco` o `facu`. Es quién figura como autor de la captura en el
  Tablero. Si lo deja vacío se deriva de `NOMBRE`.

`CERO_REUNIONES_TOKEN` es para subir las **reuniones**, otra cosa. Si no la usa, enter.

El token de capturas **no se carga acá**: va al Keychain, en el paso 5.

Si el script corre sin terminal interactiva, escribí vos el archivo con los valores que te dé.

## Paso 3 — Compilar

```bash
./Scripts/build.sh
```

Deja `/Applications/Grabador de Llamadas.app`. Mirá lo que imprime sobre la firma:

- **"firmando con: Apple Development…"** — perfecto.
- **"firmando ad-hoc"** — funciona igual, pero avisale de dos consecuencias: si alguna vez
  recompila va a tener que reconceder los permisos de macOS, y macOS le va a preguntar una
  vez por el acceso al llavero (**hay que darle "Permitir siempre"**). Se evita con un Apple
  ID gratis en Xcode → Settings → Accounts, que da un certificado.

## Paso 4 — Permisos (*requiere a la persona*)

**Este es el paso donde falla todo el mundo.** No lo abrevies.

```bash
open -a "/Applications/Grabador de Llamadas.app"
```

Pedile esto, en este orden exacto:

1. Clic en el ícono **∿** de la barra de menú → **Revisar permisos…**
2. Aceptar el permiso de **Micrófono**.
3. En Ajustes del Sistema, activar **Grabador de Llamadas** en **Grabación de Pantalla**.
   Es un permiso aparte del de micrófono y hay que tildarlo a mano: vos podés abrir el panel
   (la app tiene el botón "Abrir Ajustes"), no podés tildar la casilla.
4. **Salir de la app y volver a abrirla.** macOS no aplica el permiso de pantalla hasta que
   la app reinicia. Este paso se saltea siempre.

Sin el permiso de pantalla la captura sale en negro o no sale, y parece un bug del código.
Es el mismo permiso que usa la grabación de llamadas, así que si ya grababa llamadas, ya está.

## Paso 5 — El token (*requiere a la persona*)

El `CERO_CAPTURAS_TOKEN` se lo pasa Facu. Vos no lo podés generar, y **no lo escribas en
ningún archivo del repo ni en el `config`**: un Bearer commiteado es un Bearer filtrado.
Si todavía no lo tiene, pará acá y decile que se lo pida — el resto ya quedó funcionando y
el token se carga después sin recompilar nada.

Pedile que lo cargue así:

> Ícono **∿** → **Configurar el token de capturas…** → pegalo → Guardar.

Queda en el Keychain de esa Mac, escrito por la propia app para que después pueda leerlo sin
que macOS vuelva a preguntar.

Si preferís hacerlo vos sin que el token pase por el historial del shell, pedile que te lo
dé y corré:

```bash
printf '%s' 'EL-TOKEN' | "/Applications/Grabador de Llamadas.app/Contents/MacOS/GrabadorLlamadas" --guardar-token
```

Ojo: escrito así en una línea de comando, el token queda en el historial de tu shell. El
camino del menú es mejor.

## Paso 6 — Verificar

Primero el chequeo general:

```bash
pkill -f GrabadorLlamadas
rm -f "$HOME/Library/Application Support/GrabadorLlamadas/chequeo.txt"
open -n -W -a "/Applications/Grabador de Llamadas.app" --args --chequear
cat "$HOME/Library/Application Support/GrabadorLlamadas/chequeo.txt"
```

Tiene que decir OK en **Permiso de Grabación de Pantalla**, **Permiso de Micrófono** y
**Captura rápida**. El `-W` hace que `open` no vuelva hasta que la app termina; no metas un
`sleep`.

**Corré el chequeo con `open`, no ejecutando el binario desde la terminal.** Los permisos de
macOS se evalúan contra el *proceso responsable*: lanzado desde una terminal hereda los
permisos de ésta y te da falsos positivos.

Después, la prueba de punta a punta. **Esta manda un pendiente de verdad al Tablero**, que
es lo único que prueba que el token sirve:

```bash
open -n -W -a "/Applications/Grabador de Llamadas.app" --args \
  --capturar --texto "ops prueba de instalación de la captura rápida"
cat "$HOME/Library/Application Support/GrabadorLlamadas/ultima-captura.txt"
```

Tiene que dar:

```
OK    captura — captura.png, … bytes
      autor: …
      cockpit: https://ops.ceroplatform.com
      token: guardado
OK    envío — el pendiente ya está en el Tablero
```

Decile que abra el Tablero, que va a ver "prueba de instalación de la captura rápida" en
**cero-ops** → **Para hacer**, sin dueño, con la captura adjunta, y **que la tilde como
hecha**.

Si querés probar sin escribir en el Tablero, agregá `--sin-mandar`: saca la captura, arma la
nota, imprime el informe y descarta el material.

## Paso 7 — Mostrarle cómo se usa

Que apriete **⌥⌘C** y vea la ventanita. Contale, en este orden:

- La pantalla ya quedó congelada en el momento en que apretó. Puede tardar lo que quiera.
- **⌘R** empieza y corta el dictado. La transcripción tarda un segundo y cae en el campo,
  editable.
- **Empezá la frase con el proyecto**: `ops`, `arq`, `platform` o `app`. El cockpit lo
  saca de ahí solo y no lo deja en el título. "ops arreglar el botón de merge" entra a
  cero-ops con el título "arreglar el botón de merge".
- El desplegable es para cuando whisper entendió mal el proyecto. Gana sobre lo dictado.
- **Enter** manda, **Escape** descarta.
- Si se corta internet, la nota queda guardada y se sube sola. El menú dice cuántas hay sin
  subir.

## Fallas conocidas

**La captura sale en negro o el informe dice "FALTA captura".** Falta el permiso de
Grabación de Pantalla, o se dio y no se reinició la app. Repetí el paso 4 entero. Si jura
que lo dio, seguramente cambió la firma de la app y macOS la trata como una entidad nueva,
con entradas viejas en la lista de Ajustes:

```bash
tccutil reset ScreenCapture com.facu.grabador-llamadas
```

Eso deja el permiso en "sin decidir", que es lo que hace que macOS vuelva a mostrar el
diálogo en vez de ignorar el pedido en silencio. Después repetí el paso 4.

**El menú dice "⌥⌘C ocupado".** Otra app ya tiene esa combinación registrada. macOS no dice
cuál. La captura rápida funciona igual desde el ítem del menú; si molesta, hay que buscar la
app que la usa (suele ser un lanzador tipo Raycast o Alfred) y cambiarla ahí.

**El envío da 401.** El token está mal o lo rotaron. Que se lo pida de nuevo a Facu y lo
vuelva a pegar en el menú. Las notas que fallaron con 401 quedan guardadas: después de cargar el token
nuevo, **∿ → Reintentar las capturas sin subir**.

**Dice "hay token pero falta CERO_OPS_URL".** Faltó el paso 2. Agregá
`CERO_OPS_URL="https://ops.ceroplatform.com"` a
`~/Library/Application Support/GrabadorLlamadas/config`.

**macOS pregunta por el llavero cada vez.** Pasa sólo con la app firmada ad-hoc, después de
un rebuild. Decile que le dé **"Permitir siempre"**. Con un certificado Apple Development no
vuelve a pasar.

**El botón de grabar está deshabilitado.** Hay una llamada grabándose y el micrófono es de
ella. Se escribe la nota a mano, o se para la llamada primero.

**No se transcribe nada.** Falta whisper o el modelo. Corré `./Scripts/instalar.sh` otra vez.
Se ve en el chequeo del paso 6.
