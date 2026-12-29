#!/bin/sh
# Compila, prueba, firma e instala Explorer en este Mac (sin GitHub).
# Uso: sh Scripts/install_local.sh            (sin pruebas, rápido)
#      sh Scripts/install_local.sh --tests    (con todas las pruebas antes)
#      sh Scripts/install_local.sh --sin-publicar   (no la sube a GitHub)
#      sh Scripts/install_local.sh --sin-certificado   (firma suelta: macOS olvida los permisos)
# Firma con «Explorer Firma» si está en el llavero y, si no, con el certificado propio de este Mac
# (Scripts/local_signing.sh, lo crea la primera vez): los permisos de macOS se dan una sola vez.
set -e
cd "$(dirname "$0")/.."

TESTS=0; PUBLISH=1; SIGN="Explorer Firma"; KEYCHAIN=""
for option in "$@"; do
  case "$option" in
    --tests) TESTS=1 ;;
    --sin-certificado) SIGN="-"; PUBLISH=0 ;;
    --sin-publicar) PUBLISH=0 ;;
    *) echo "No conozco la opción «${option}»"; exit 1 ;;
  esac
done

# Antes de compilar: si falla la firma, no se toca lo instalado.
SIGN_NAME="$SIGN"
if [ "$SIGN" != "-" ] && ! security find-identity -p codesigning | grep -q "\"$SIGN\""; then
  LOCAL=$(sh Scripts/local_signing.sh) || {
    echo "No se instala nada: no se pudo preparar el certificado de este Mac."
    echo "  · Para instalar sin él: sh Scripts/install_local.sh --sin-certificado"
    echo "    (macOS lo tomará por otra app: habrá que volver a dar los permisos en Ajustes → Sistema → Permisos)"
    exit 3
  }
  SIGN="${LOCAL%%|*}"; KEYCHAIN="${LOCAL#*|}"; SIGN_NAME="el certificado de este Mac"
fi

if [ "$TESTS" = 1 ]; then
  echo "==> Pruebas"
  Scripts/test.sh || { echo "Las pruebas fallaron"; exit 1; }
fi

echo "==> Compilando"
export PATH="$(ruby -e 'print Gem.user_dir')/bin:$PATH"
ruby Scripts/generate_xcode_project.rb >/dev/null
xcodebuild -project Freeloader.xcodeproj -target Freeloader -configuration Release \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM="" build 2>&1 \
  | grep -E "error:|BUILD (SUCCEEDED|FAILED)"
git checkout -- Freeloader.xcodeproj/project.pbxproj 2>/dev/null || true

APP=build/Release/Explorer.app
PLIST="$APP/Contents/Info.plist"
VERSION=$(sh Scripts/version.sh) # feat: sube Y, fix:/remove: suben Z
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :FLBuildNumber 9999" "$PLIST" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Add :FLBuildNumber string 9999" "$PLIST"

if [ "$SIGN" = "-" ]; then echo "==> Firmando sin certificado (macOS olvidará los permisos)"; else echo "==> Firmando con ${SIGN_NAME} (conserva los permisos de macOS)"; fi
if [ -n "$KEYCHAIN" ]; then codesign --force --deep --keychain "$KEYCHAIN" --sign "$SIGN" "$APP"
else codesign --force --deep --sign "$SIGN" "$APP"; fi
codesign --verify --deep --strict "$APP"

# macOS ata los permisos a esta identidad: si cambia, se pierden todos. No se instala sin avisar.
requirement() { codesign -d -r- "$1" 2>/dev/null | grep '^designated'; }
if [ -d /Applications/Explorer.app ] && [ "$SIGN" != "-" ] && [ "$(requirement /Applications/Explorer.app)" != "$(requirement "$APP")" ]; then
  echo "No se instala nada: la firma no es la de la app instalada y macOS volvería a pedir todos los permisos."
  echo "  · Instalada: $(requirement /Applications/Explorer.app)"
  echo "  · Nueva:     $(requirement "$APP")"
  exit 4
fi

echo "==> Instalando Explorer $VERSION"
RUNNING="/Applications/Explorer.app/Contents/MacOS/Explorer"
rm -f "$(getconf DARWIN_USER_TEMP_DIR)com.explorer.permission" # si se estaba activando un permiso, que no se abra la versión vieja
osascript -e 'tell application id "com.miguelrodriguez.NuFinder" to quit' 2>/dev/null || true
# Esperar de verdad a que se cierre (antes: 2 s fijos y, si no se cerraba, seguía la versión vieja).
for _ in $(seq 1 30); do pgrep -f "$RUNNING" >/dev/null || break; sleep 0.5; done
# Si no hizo caso (hoja abierta → «Cancelado», -128), se cierra igual: el usuario quiere la versión nueva siempre.
if pgrep -f "$RUNNING" >/dev/null; then
  pkill -TERM -f "$RUNNING" || true
  for _ in $(seq 1 20); do pgrep -f "$RUNNING" >/dev/null || break; sleep 0.5; done
fi
WAS_OPEN=0
if pgrep -f "$RUNNING" >/dev/null; then WAS_OPEN=1; fi
rm -rf /Applications/Explorer.app
ditto "$APP" /Applications/Explorer.app
xattr -dr com.apple.quarantine /Applications/Explorer.app
if [ "$WAS_OPEN" = 1 ]; then
  echo "AVISO: Explorer no se cerró ni con TERM. Sigue abierta la versión anterior: ciérrala con ⌘Q y ábrela para usar la $VERSION."
  exit 2
fi
open /Applications/Explorer.app
for _ in $(seq 1 20); do pgrep -f "$RUNNING" >/dev/null && break; sleep 0.5; done
echo "Listo: Explorer $VERSION instalado y abierto"

# Sin esto «Buscar actualizaciones…» dice que ya está al día: GitHub no consigue Macs para compilar.
if [ "$PUBLISH" = 1 ]; then sh Scripts/publish_release.sh "$APP" || echo "AVISO: instalada, pero no publicada."; fi
