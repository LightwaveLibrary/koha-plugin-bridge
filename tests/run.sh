#!/bin/sh
# Check that every module compiles, then run the tests.
# Needs Perl with CGI, XML::LibXML and DBI, and Python 3. Template Toolkit is
# optional: it checks that the language files are valid Koha translation files.
set -eu
cd "$(dirname "$0")/.."
for part in export import; do
    find "$part" -name '*.pm' | sort | while read -r module; do
        perl -Itests/lib -I"$part" -c "$module" 2>&1 | grep -v 'syntax OK$' |
            grep -v 'Statement unlikely\|Maybe you meant system\|used only once' || true
        perl -Itests/lib -I"$part" -c "$module" 2>/dev/null
    done
done
prove -Itests/lib -Iimport tests
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests
sh -n server/install.sh
