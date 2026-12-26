# Koha Bridge

Koha Bridge moves a library's data from one Koha server to another, including
between different Koha versions. It is two Koha plugins:

- **Koha Bridge Export** (`export/`) runs on the old server. It reads the
  official Koha tables and the source configuration, and creates one ZIP.
- **Koha Bridge Import** (`import/`) runs on the new server. It makes a verified
  recovery backup, then **replaces the existing library data** with the ZIP's
  data, adapting it to the new server's Koha version.

The bundled table lists cover Koha 3.18 to 26.05.

> **Keep export ZIPs private.** They contain the library's data, passwords and
> encryption keys. Never commit one to this repository.

## Build

    ./build.sh

This needs `zip`, and writes an installable `.kpz` file for each plugin to `dist/`.

## Use

Both plugins need a superlibrarian account.

1. Install the export plugin on the old server, open it, choose **Create
   export**, and download the ZIP.
2. Install the import plugin on the new server, open it, and upload the ZIP.
3. When the import finishes, download the report and the recovery backup, then
   sign out, close the browser, and log in again.

The import clears the old data first and then commits table by table. If it
stops partway, restore the recovery backup before trying again.

### Uploads over 100 MB through Cloudflare

Cloudflare rejects uploads over 100 MB on its Free and Pro plans. For a larger
ZIP, switch the staff site's DNS record to "DNS only" during the import, then
switch it back to "Proxied".

## Known gaps

This source was recovered from the packaged 0.3.13 plugins. The code refers to
these files, which were not in the packages:

- `apply_koha_bridge_configuration.py` and
  `/usr/local/libexec/koha-bridge-apply-runtime-<instance>`, which apply the
  imported login and mail settings.
- `tools/build_schema_families.py`, which generates `SchemaFamilies.pm`.
- The web server configuration for `/bridgestatus.html`, `/bridgestatus.json`
  and `/bridge-assets/`.
