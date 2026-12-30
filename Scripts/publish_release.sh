#!/bin/sh
# Publica en GitHub la app compilada en este Mac, para que «Buscar actualizaciones…» la encuentre.
# Uso: sh Scripts/publish_release.sh [ruta de Explorer.app]   (lo llama install_local.sh)
set -e
cd "$(dirname "$0")/.."
APP="${1:-build/Release/Explorer.app}"
REPO="SebastianEPH/Explorer-macOS"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")

[ -z "$(git status --porcelain)" ] || { echo "No se publica: hay cambios sin guardar en un commit."; exit 1; }
git fetch -q origin main
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || { echo "No se publica: falta subir los commits (git push)."; exit 1; }
[ "$VERSION" = "$(sh Scripts/version.sh)" ] || { echo "No se publica: la app es la $VERSION y el código es la $(sh Scripts/version.sh)."; exit 1; }
codesign --verify --deep --strict "$APP"
# Los demás Macs solo aceptan sin avisos la misma firma: publicar con otra los dejaría sin poder actualizar.
CERT=$(sed -n 's/.*publishedCertificate = "\([0-9a-f]*\)".*/\1/p' Sources/NuFinder/Fork/Sistema/UpdateInstaller.swift)
codesign -d -r- "$APP" 2>/dev/null | grep -q "certificate leaf = H\"$CERT\"" || {
  echo "No se publica: esta app no lleva el certificado de las versiones publicadas."
  echo "  Está en ~/.explorer/firma del Mac que publica: cópialo a este Mac o publica desde aquel."; exit 1; }
if gh release view "v$VERSION" -R "$REPO" >/dev/null 2>&1; then echo "La $VERSION ya estaba publicada."; exit 0; fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
ditto -c -k --keepParent "$APP" "$WORK/Explorer.zip"
PREV=$(gh release view -R "$REPO" --json tagName -q .tagName 2>/dev/null || true)
git fetch -q --tags origin
sh Scripts/release_notes.sh "$PREV" > "$WORK/notas.md"
gh release create "v$VERSION" "$WORK/Explorer.zip" -R "$REPO" --title "Explorer $VERSION" \
  --notes-file "$WORK/notas.md" --target "$(git rev-parse HEAD)" --latest >/dev/null
echo "Publicada la $VERSION: «Buscar actualizaciones…» ya la encuentra."
