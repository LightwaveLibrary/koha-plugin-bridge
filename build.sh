#!/bin/sh
# Package both plugins as installable .kpz files in dist/.
set -eu
cd "$(dirname "$0")"
mkdir -p dist
for part in export import; do
    case $part in export) name=Export ;; import) name=Import ;; esac
    version=$(sed -n "s/^our \$VERSION = '\([0-9.]*\)';.*/\1/p" "$part/Koha/Plugin/Pro/Koha/$name.pm")
    [ -n "$version" ] || { echo "No version found for $part" >&2; exit 1; }
    out="$PWD/dist/koha-bridge-$part-$version.kpz"
    rm -f "$out"
    (cd "$part" && zip -qrX "$out" Koha)
    echo "$out"
done
