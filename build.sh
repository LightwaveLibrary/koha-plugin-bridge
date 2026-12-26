#!/bin/sh
# Build the release files in dist/: one installable .kpz for each plugin, the
# server files, and their checksums. Both plugins must have the same version.
set -eu
cd "$(dirname "$0")"

version_of() { sed -n "s/^our \$VERSION = '\([0-9.]*\)';.*/\1/p" "$1"; }
version=$(version_of import/Koha/Plugin/Pro/Koha/Import.pm)
[ -n "$version" ] || { echo "No version found in Import.pm" >&2; exit 1; }
[ "$version" = "$(version_of export/Koha/Plugin/Pro/Koha/Export.pm)" ] ||
    { echo "Import.pm and Export.pm have different versions" >&2; exit 1; }
if [ "${1:-}" = --version ]; then echo "$version"; exit; fi

rm -rf dist
mkdir dist
dist=$PWD/dist
for part in export import; do
    (cd "$part" && zip -qrX "$dist/koha-bridge-$part-$version.kpz" Koha)
done
tar -czf "$dist/koha-bridge-server-$version.tar.gz" --owner=0 --group=0 \
    --exclude=__pycache__ --transform "s,^server,koha-bridge-server-$version," server
(cd dist && sha256sum koha-bridge-* > SHA256SUMS && cat SHA256SUMS)
