#!/bin/sh
# Certificado de firma propio de este Mac: así macOS reconoce cada versión de Explorer como la misma app y los
# permisos se dan una sola vez. Lo crea la primera vez y escribe «huella|llavero», lo que necesita codesign.
# Va en un llavero aparte (~/.explorer/firma, solo para tu usuario): no toca el de inicio de sesión, no pide
# contraseñas y no se marca como de confianza para nada más.
# Uso: sh Scripts/local_signing.sh [carpeta]
set -e
umask 077
DIR="${1:-$HOME/.explorer/firma}"
NAME="Explorer Firma (este Mac)"
KEYCHAIN="$DIR/firma.keychain-db"

if [ ! -f "$KEYCHAIN" ] || [ ! -f "$DIR/.clave" ]; then
  if [ -e "$KEYCHAIN" ]; then echo "Falta $DIR/.clave: no se puede usar el certificado que hay ahí" >&2; exit 1; fi
  mkdir -p "$DIR"; chmod 700 "$DIR"
  TMP=$(mktemp -d "$DIR/nueva.XXXXXX")
  trap 'rm -rf "$TMP"' EXIT
  /usr/bin/openssl rand -hex 24 > "$TMP/clave"
  KEY=$(cat "$TMP/clave")
  printf '[req]\ndistinguished_name=dn\nx509_extensions=v3\nprompt=no\n[dn]\nCN=%s\n[v3]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' "$NAME" > "$TMP/c.cnf"
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$TMP/c.cnf" -keyout "$TMP/k.pem" -out "$TMP/c.pem" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$TMP/k.pem" -in "$TMP/c.pem" -name "$NAME" -out "$TMP/c.p12" -passout "file:$TMP/clave"
  security create-keychain -p "$KEY" "$TMP/firma.keychain-db"
  security set-keychain-settings "$TMP/firma.keychain-db" # sin bloqueo por tiempo
  security import "$TMP/c.p12" -k "$TMP/firma.keychain-db" -P "$KEY" -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple: -s -k "$KEY" "$TMP/firma.keychain-db" >/dev/null 2>&1
  mv "$TMP/clave" "$DIR/.clave"
  mv "$TMP/firma.keychain-db" "$KEYCHAIN" # al final: o queda entero o no queda nada
fi

security unlock-keychain -p "$(cat "$DIR/.clave")" "$KEYCHAIN"
HASH=$(security find-certificate -c "$NAME" -Z "$KEYCHAIN" | awk '/SHA-1/ {print $NF}')
[ -n "$HASH" ] || { echo "No encuentro el certificado en $KEYCHAIN" >&2; exit 1; }
echo "$HASH|$KEYCHAIN"
