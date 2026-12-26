#!/bin/sh
# Set the version of both plugins: tools/set_version.sh v0.3.15
set -eu
cd "$(dirname "$0")/.."
version=${1#v}
printf '%s\n' "$version" | grep -Eqx '(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){2}' ||
    { echo "Use a version like v0.3.15" >&2; exit 1; }
current=$(./build.sh --version)
newest=$(printf '%s\n%s\n' "$current" "$version" | sort -V | tail -n 1)
[ "$newest" = "$version" ] ||
    { echo "v$version is older than the current version, v$current" >&2; exit 1; }
[ "$version" != "$current" ] || exit 0
sed -i -e "s/^our \$VERSION = '[0-9.]*';/our \$VERSION = '$version';/" \
    -e "s/date_updated=>'[0-9-]*'/date_updated=>'$(date -u +%F)'/" \
    export/Koha/Plugin/Pro/Koha/Export.pm import/Koha/Plugin/Pro/Koha/Import.pm
[ "$(./build.sh --version)" = "$version" ] || { echo "The version was not set" >&2; exit 1; }
