#!/bin/sh
# Compila, prueba, firma e instala Explorer en este Mac (sin GitHub).
# Uso: sh Scripts/install_local.sh            (sin pruebas, rápido)
#      sh Scripts/install_local.sh --tests    (con todas las pruebas antes)
set -e
cd "$(dirname "$0")/.."

if [ "$1" = "--tests" ]; then
  echo "==> Pruebas"
  log=$(mktemp)
  if swift test >"$log" 2>&1; then status=0; else status=1; fi
  grep -E "error:|✘|Test run with" "$log"
  rm -f "$log"
  [ "$status" = 0 ] || { echo "Las pruebas fallaron"; exit 1; }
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
BASE=$(tr -d '[:space:]' < VERSION)
SINCE=$(git log -1 --format=%H -- VERSION)
VERSION="$BASE.$(git rev-list --count "$SINCE"..HEAD)"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :FLBuildNumber 9999" "$PLIST" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Add :FLBuildNumber string 9999" "$PLIST"

echo "==> Firmando con «Explorer Firma» (conserva los permisos de macOS)"
codesign --force --deep --sign "Explorer Firma" "$APP"
codesign --verify --deep --strict "$APP"

echo "==> Instalando Explorer $VERSION"
RUNNING="/Applications/Explorer.app/Contents/MacOS/Explorer"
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
