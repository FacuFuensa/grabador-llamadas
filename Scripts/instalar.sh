#!/bin/zsh
# Instala todo lo que hace falta y deja la configuración personal lista.
# Pensado para correrse en una Mac nueva, no sólo en la del autor.
set -uo pipefail

SOPORTE="$HOME/Library/Application Support/GrabadorLlamadas"
MODELO="$SOPORTE/models/ggml-large-v3-turbo.bin"
URL="https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo.bin"

fallar() { echo; echo "✗ $1"; echo; exit 1; }

echo "=== revisando la Mac ==="

MAJOR=$(sw_vers -productVersion | cut -d. -f1)
if (( MAJOR < 15 )); then
  fallar "Hace falta macOS 15 (Sequoia) o superior; esta Mac tiene $(sw_vers -productVersion).
   La app usa una API de captura de micrófono que no existe en versiones anteriores."
fi
echo "macOS $(sw_vers -productVersion): ok"

if ! command -v swift >/dev/null; then
  fallar "Falta el compilador de Swift. Instalá las herramientas de línea de comandos con:
     xcode-select --install
   Después volvé a correr este script."
fi
echo "swift: ok"

if ! command -v brew >/dev/null; then
  fallar "Falta Homebrew. Instalalo desde https://brew.sh y volvé a correr este script."
fi
echo "brew: ok"

echo
echo "=== dependencias ==="

for FORMULA in ffmpeg whisper-cpp; do
  BIN=$([[ "$FORMULA" == whisper-cpp ]] && echo whisper-cli || echo "$FORMULA")
  if command -v "$BIN" >/dev/null; then
    echo "$BIN: ok"
  else
    echo "--- instalando $FORMULA (puede tardar unos minutos)"
    brew install "$FORMULA" || fallar "No se pudo instalar $FORMULA."
  fi
done

mkdir -p "$SOPORTE/models"
if [[ -f "$MODELO" ]]; then
  echo "modelo de whisper: ok ($(du -h "$MODELO" | cut -f1))"
else
  echo "--- bajando el modelo en español (~1,6 GB, una sola vez)"
  curl -L --fail --progress-bar -o "$MODELO.parcial" "$URL" \
    || fallar "Falló la descarga del modelo. Revisá la conexión y volvé a intentar."
  mv "$MODELO.parcial" "$MODELO"
  echo "modelo: listo ($(du -h "$MODELO" | cut -f1))"
fi

echo
echo "=== tu configuración ==="

if [[ -f "$SOPORTE/config" ]]; then
  echo "ya configurado:"
  sed 's/^/  /' "$SOPORTE/config"
  echo "  (editá $SOPORTE/config si querés cambiarlo)"
else
  DEFECTO=$(id -F 2>/dev/null | awk '{print $1}')
  DEFECTO=${DEFECTO:-$USER}
  if [[ -t 0 ]]; then
    echo -n "¿Cómo querés que se etiquete tu voz en las transcripciones? [$DEFECTO]: "
    read -r NOMBRE
    echo -n "¿De qué suelen ser tus llamadas? (enter para omitir): "
    read -r CONTEXTO
    echo -n "¿Quién sos en el cockpit? mateo / joaco / facu (enter para omitir): "
    read -r AUTOR
    echo -n "URL del cockpit cero-ops (enter para no subir nada): "
    read -r CERO_OPS_URL
    if [[ -n "$CERO_OPS_URL" ]]; then
      echo -n "Token de ingesta (CERO_REUNIONES_TOKEN): "
      read -r CERO_REUNIONES_TOKEN
    fi
  fi
  NOMBRE=${NOMBRE:-$DEFECTO}
  cat > "$SOPORTE/config" <<CONF
# Cómo se etiqueta tu pista de micrófono en la transcripción.
NOMBRE="${NOMBRE}"
# Contexto opcional para que el resumen apunte a lo que te importa.
# Ej: "charlas con mis hermanos sobre un proyecto web"
CONTEXTO="${CONTEXTO:-}"

# Quién sos en el cockpit: mateo, joaco o facu. Es el "autor" de las capturas rápidas.
# Si lo dejás vacío se deriva de NOMBRE; si tampoco da, la captura entra sin autor.
AUTOR="${AUTOR:-}"

# Opcional: subir cada reunión al cockpit cero-ops (pestaña Transcripts), para
# tener los resúmenes de todos juntos y poder tildar los pendientes.
# Dejalas vacías si no lo usás: la grabación queda igual en esta Mac.
CERO_OPS_URL="${CERO_OPS_URL:-}"
CERO_REUNIONES_TOKEN="${CERO_REUNIONES_TOKEN:-}"
CONF
  echo "guardado en $SOPORTE/config"
fi

echo
if ! command -v claude >/dev/null \
   && [[ ! -x "$HOME/.claude/local/claude" ]] \
   && ! ls "$HOME"/.nvm/versions/node/*/bin/claude >/dev/null 2>&1; then
  echo "aviso: no encontré el CLI de 'claude'. Sin él vas a tener transcripción pero no"
  echo "       resumen automático. Se instala desde https://claude.com/claude-code"
fi

if [[ -n "$(sed -n 's/^CERO_OPS_URL="\(.*\)"/\1/p' "$SOPORTE/config" 2>/dev/null)" ]]; then
  echo
  echo "captura rápida: el token va al Keychain, no a este archivo. Después de compilar,"
  echo "               abrí la app y usá el menú ∿ → «Configurar el token de capturas…»."
fi

echo "=== listo. Ahora compilá con: ./Scripts/build.sh ==="
