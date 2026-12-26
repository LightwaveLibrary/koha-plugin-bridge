Koha Bridge uses two plugins with matching versions: Export on the source Koha server and Import on the destination.

| File | Install it on |
| --- | --- |
| `koha-bridge-export-VERSION.kpz` | The source (old) Koha server |
| `koha-bridge-import-VERSION.kpz` | The destination (new) Koha server |
| `koha-bridge-server-VERSION.tar.gz` | Optional: the destination server, as root |

The plugin pages follow your Koha language: English, Spanish, French, Welsh, Scottish Gaelic or Irish. The translations are drafts that native speakers haven't reviewed yet.

## Run an export and import

1. Install `koha-bridge-export-VERSION.kpz` on the source through Koha's plugin manager.
2. Open **Koha Bridge Export**, tick the optional items to bring across, choose **Create export** (or **Create fresh export**), wait for it to finish, and download the ZIP.
3. Install `koha-bridge-import-VERSION.kpz` on the destination.
4. If the destination is behind Cloudflare, read the tip on the import page first.
5. Open **Koha Bridge Import**, select the fresh ZIP under **Export ZIP**, then click **Import ZIP**.
6. When it finishes, download the import report and the existing database backup. Sign out, close the browser, and sign in again. Restart the destination's Plack if settings were applied.

> [!WARNING]
> The import replaces the destination's library data. The export ZIP can contain credentials, so keep it private.

Full instructions: https://koha.pro/bridge/instructions.html
