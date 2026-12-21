#!/bin/sh
# Versión X.Y.Z sacada de los commits (la usan install_local.sh y el pipeline):
# X.Y = archivo VERSION (se sube a mano para un cambio enorme, p. ej. 2.0);
# cada commit «feat:» después del último cambio de VERSION sube Y y pone Z a 0;
# cualquier otro (fix:, remove:…) sube Z.  Ej.: 1.0 + feat, fix, fix, feat, fix → 1.2.1
set -e
cd "$(dirname "$0")/.."
BASE=$(tr -d '[:space:]' < VERSION)
MAJOR=${BASE%%.*}
MINOR=${BASE#*.}
PATCH=0
SINCE=$(git log -1 --format=%H -- VERSION)
for subject in $(git log --reverse --format='%s' "$SINCE"..HEAD | sed 's/[[:space:]].*//'); do
  case "$subject" in
    feat:*|feat\(*|feat!*) MINOR=$((MINOR + 1)); PATCH=0 ;;
    *) PATCH=$((PATCH + 1)) ;;
  esac
done
echo "$MAJOR.$MINOR.$PATCH"
