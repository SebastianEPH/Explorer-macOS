#!/bin/bash
# Todas las pruebas, rápido y sin que se estorben: compila una vez y corre cada suite en su propio
# proceso, varias a la vez, cada una con sus propios ajustes (UserDefaults). Con «swift test» van todas
# en el mismo: se quitan el foco y se cambian las opciones unas a otras, y fallaban sin que Explorer
# tuviera ningún fallo.
# Uso: Scripts/test.sh                 (todas)
#      Scripts/test.sh Undo Transfer   (solo las suites o pruebas cuyo nombre contenga eso)
cd "$(dirname "$0")/.." || exit 1

LOGS=$(mktemp -d)
PREFIX="explorer-pruebas-$$"
LIMIT=240 # segundos por grupo: si uno se cuelga, se corta y cuenta como fallo
cleanup() {
  pkill -9 -f "/$PREFIX-" # solo los de esta ejecución (el nombre lleva su número)
  rm -f "$HOME/Library/Preferences/$PREFIX"-*.plist
  rm -rf "$LOGS"
}
trap cleanup EXIT
trap "exit 1" INT TERM

failed=0; total=0
if [ $# = 0 ]; then python3 Scripts/check_translations.py || failed=1; fi

echo "==> Compilando"
if ! swift build --build-tests >"$LOGS/build" 2>&1; then
  sed 's/\x1b\[[0-9;]*m//g' "$LOGS/build" | grep -E "error:" | sort -u; exit 1
fi

# Las ventanas de las pruebas, como la app instalada: mi configuración y en español.
# `EXPLORER_MY_SETTINGS=0 Scripts/test.sh` las corre con los valores de fábrica.
export EXPLORER_MY_SETTINGS="${EXPLORER_MY_SETTINGS:-1}"
export EXPLORER_TESTS=1 # ningún aviso se queda esperando un clic

PLATFORM=$(xcrun --show-sdk-platform-path)
HELPER=$(find "$(xcode-select -p)/Toolchains" -name swiftpm-testing-helper 2>/dev/null | head -1)
BUNDLE="$(swift build --show-bin-path)/NuFinderTests.xctest/Contents/MacOS/NuFinderTests"
[ -f "$BUNDLE" ] || BUNDLE=$(find -L .build -path "*NuFinderTests.xctest/Contents/MacOS/NuFinderTests" | head -1)
if [ ! -x "$HELPER" ] || [ ! -f "$BUNDLE" ]; then echo "No encuentro el binario de pruebas: uso «swift test»"; exec swift test; fi

testing() { # nombre del programa, argumentos…
  local program="$LOGS/$PREFIX-$1"; shift
  [ -f "$program" ] || cp "$HELPER" "$program" # macOS guarda los ajustes por nombre de programa
  [ "$EXPLORER_MY_SETTINGS" = 1 ] && [ ! -d "$LOGS/es.lproj" ] && cp -R Localization/*.lproj "$LOGS/" 2>/dev/null
  export DYLD_FRAMEWORK_PATH="$PLATFORM/Developer/Library/Frameworks" DYLD_LIBRARY_PATH="$PLATFORM/Developer/usr/lib"
  if [ "$EXPLORER_MY_SETTINGS" = 1 ]; then set -- "$@" -AppleLanguages "(es)"; fi
  exec "$program" --test-bundle-path "$BUNDLE" "$BUNDLE" --testing-library swift-testing "$@"
}

run() { # nombre, filtro
  ( testing "$1" --filter "$2" ) >"$LOGS/$1.log" 2>&1 &
  local pid=$! waited=0
  while kill -0 $pid 2>/dev/null; do
    sleep 0.2; waited=$((waited + 1))
    if [ $waited -ge $((LIMIT * 5)) ]; then kill -9 $pid; echo "error: cortado: no terminó en $LIMIT s" >>"$LOGS/$1.log"; break; fi
  done
  wait $pid 2>/dev/null
  echo $? >"$LOGS/$1.status"
}

( testing lista --list-tests ) 2>/dev/null | grep "^NuFinderTests\." | sort -u >"$LOGS/lista"
if [ $# -gt 0 ]; then
  grep -E "$(IFS='|'; echo "$*")" "$LOGS/lista" >"$LOGS/elegidas"; mv "$LOGS/elegidas" "$LOGS/lista"
fi
EXPECTED=$(wc -l <"$LOGS/lista" | tr -d ' ')
[ "$EXPECTED" -gt 0 ] || { echo "Ninguna prueba coincide"; exit 1; }
SUITES=$(sed -E 's/^NuFinderTests\.([A-Za-z0-9_]+).*/\1/' "$LOGS/lista" | sort -u)

# Cada trabajo = un nombre y un filtro. Las suites largas (sus pruebas van en serie) se reparten en partes; van primero.
JOBS=()
for name in RenameFlowTests TabMemoryScenarioTests WindowUITests TypeToSelectTests; do
  echo "$SUITES" | grep -qx "$name" || continue
  for part in 0 1 2; do
    tests=$(grep -E "^NuFinderTests\.$name/" "$LOGS/lista" | sed -E 's/^[^/]*\/(.*)\(.*$/\1/' | awk "NR % 3 == $part" | paste -sd '|' -)
    [ -n "$tests" ] && JOBS+=("$name-$part=^NuFinderTests\.$name/($tests)\(")
  done
  SUITES=$(echo "$SUITES" | grep -vx "$name")
done
for name in $SUITES; do JOBS+=("$name=^NuFinderTests\.$name(/|\(|\$)"); done

echo "==> Probando"
for job in "${JOBS[@]}"; do
  while [ "$(jobs -rp | wc -l)" -ge 6 ]; do sleep 0.1; done # como mucho 6 a la vez
  run "${job%%=*}" "${job#*=}" &
done
wait
SUITES=$(printf '%s\n' "${JOBS[@]%%=*}")

for name in $SUITES; do
  log="$LOGS/$name.log"
  count=$(grep -oE "Test run with [0-9]+" "$log" | grep -oE "[0-9]+$" | tail -1)
  total=$((total + ${count:-0}))
  if [ "$(cat "$LOGS/$name.status")" = 0 ] && [ "${count:-0}" -gt 0 ]; then
    [ $# -gt 0 ] && echo "  ✔ $name ($count)"
  else
    failed=1; echo "  ✘ $name (${count:-se cerró a mitad})"
    grep -E "✘ Test .*recorded|Fatal error|error:" "$log" | cut -c1-300; [ -z "$count" ] && tail -3 "$log"
  fi
done
if [ $# = 0 ] && [ "$total" -lt "$EXPECTED" ]; then failed=1; echo "Faltan pruebas: $total de $EXPECTED"; fi
if [ $failed = 0 ]; then echo "Pasan las $total pruebas"; else echo "Hay pruebas que fallan"; exit 1; fi
