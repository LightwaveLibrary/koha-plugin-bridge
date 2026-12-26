<p align="center">
  <a href="https://koha.pro/bridge/"><img src="docs/images/koha-bridge-banner.jpg" alt="Koha Bridge: a bridge connects an older Koha to a new Koha version, with arrows showing the migration path." width="100%"></a>
</p>

<h1 align="center"><img src="docs/images/icon.svg" alt="" width="30"> Koha Bridge</h1>

<p align="center"><strong>Your library. Its next chapter.</strong><br>
A clearer path from the Koha you have to the Koha you're ready for.</p>

<p align="center">
  <a href="https://github.com/LightwaveLibrary/koha-plugin-bridge/releases/latest"><img src="https://img.shields.io/github/v/release/LightwaveLibrary/koha-plugin-bridge?style=for-the-badge&label=release&labelColor=002f65&color=268563" alt="Latest release"></a>
  <a href="https://github.com/LightwaveLibrary/koha-plugin-bridge/actions/workflows/release.yml"><img src="https://img.shields.io/github/actions/workflow/status/LightwaveLibrary/koha-plugin-bridge/release.yml?branch=main&event=push&style=for-the-badge&label=build&labelColor=002f65" alt="Build status"></a>
  <img src="https://img.shields.io/badge/Koha-3.18_to_26.05-23a5e6?style=for-the-badge&labelColor=002f65" alt="Koha 3.18 to 26.05">
  <a href="#languages"><img src="https://img.shields.io/badge/languages-en_%C2%B7_es_%C2%B7_fr_%C2%B7_cy_%C2%B7_gd_%C2%B7_ga-268563?style=for-the-badge&labelColor=002f65" alt="Languages: English, Spanish, French, Welsh, Scottish Gaelic and Irish"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL_v3-07448f?style=for-the-badge&labelColor=002f65" alt="License: GPL v3"></a>
  <a href="https://koha.pro/bridge/"><img src="https://img.shields.io/badge/koha.pro-bridge-7ec9ff?style=for-the-badge&labelColor=002f65" alt="koha.pro/bridge"></a>
</p>

<p align="center">
  <a href="https://github.com/LightwaveLibrary/koha-plugin-bridge/releases/latest"><strong>Download</strong></a> ·
  <a href="https://koha.pro/bridge/instructions.html"><strong>Instructions</strong></a> ·
  <a href="#use-it"><strong>Use it</strong></a> ·
  <a href="#build-and-release"><strong>Build and release</strong></a>
</p>

Koha Bridge moves a library's data from one [Koha](https://koha-community.org/)
server to another, including between different Koha versions. It is two Koha
plugins with matching versions.

```mermaid
flowchart LR
    A["Older Koha<br/>Bridge Export"] -->|"one ZIP"| B["New Koha<br/>Bridge Import"]
    B --> C["Verified backup"] --> D["Replace library data"] --> E["Report"]
    classDef old fill:#885714,stroke:#885714,color:#ffffff
    classDef new fill:#268563,stroke:#268563,color:#ffffff
    classDef step fill:#002f65,stroke:#7ec9ff,color:#ffffff
    class A old
    class B new
    class C,D,E step
```

| Plugin | Runs on | What it does |
| --- | --- | --- |
| **Koha Bridge Export** | The old server | Reads the official Koha tables and the source configuration, and creates one ZIP. The source is read-only. |
| **Koha Bridge Import** | The new server | Makes a verified backup, **replaces the library data** with the ZIP's data, and adapts it to the new Koha version. |

> [!CAUTION]
> The import replaces all existing library data. Download the recovery backup if
> it stops partway, then run the import again. It starts from scratch, so you
> only need to restore the backup if you want the old data back or can't log in.
> If the ZIP is refused, make a new export.

> [!WARNING]
> An export ZIP contains library data, passwords and encryption keys. Keep it
> private, and never commit one to this repository.

## Use it

> [!NOTE]
> **You can run everything from the plugins' own pages in Koha.** Creating and
> downloading the export, importing it, and downloading the report and backup all
> happen in the browser. Shell commands are optional.
>
> Settings kept in Koha's database come across with the import: system
> preferences, CAS, OpenID Connect and OAuth providers, and mail servers added in
> Koha's administration pages. A few are kept in the server's `koha-conf.xml` file
> instead: LDAP, Shibboleth, the time zone and the default mail server. Tick those
> on the export page, and the [server files](#server-files-optional) apply them on
> the new server. Without the server files, set them by hand.
> The search index rebuilds itself on Zebra; other search engines need their own
> rebuild after the import.

You need plugins enabled in Koha and a superlibrarian account on both servers.

1. Download both `.kpz` files from the [latest release](https://github.com/LightwaveLibrary/koha-plugin-bridge/releases/latest).
2. Install the export plugin on the old server. Open it, tick the optional items
   to bring across, choose **Create export**, and download the ZIP. The page shows
   which items are set on that server. The ZIP leaves out anything you don't tick.
3. Install the import plugin on the new server. Open it, select the ZIP, and
   click **Import ZIP**.
4. When it finishes, download the import report and the existing database backup.
5. Sign out, close the browser, and sign in again. If the report says settings
   were applied, restart Plack.

> [!TIP]
> **Is the new server behind Cloudflare?** Before you import, turn off its WAF
> and rate limiting rules for the site. Cloudflare also rejects uploads over
> 100 MB on Free and Pro plans, or 200 MB on Business, even with those rules off.
> For a larger ZIP, switch the site's DNS record to "DNS only" during the import.
> That exposes the server's IP address, and the server needs its own valid HTTPS
> certificate. Turn everything back on afterwards.

## Languages

Both plugins follow the staff member's Koha language: English, Spanish, French,
Welsh, Scottish Gaelic or Irish. Any other language shows English. The public
progress page opens in the same language, or in the browser's when it's opened
directly. The import report and error codes stay in English.

The translations are drafts and need a native speaker's review. To correct one,
edit its file in `export/Koha/Plugin/Pro/Koha/Export/i18n/` or
`import/Koha/Plugin/Pro/Koha/Import/i18n/`. To add a language, copy a translated
file such as `fr.inc`, name it after the language's code (`de.inc`), and translate
the text in quotes. Anything left out shows in English.

## Server files (optional)

Without these, library data still imports, but three things don't happen on
their own: settings from the old server's `koha-conf.xml` (LDAP, Shibboleth, time
zone and default mail server) aren't applied, the public progress page doesn't
load, and imported template images don't show. Settings kept in Koha's database
come across either way.

They're for Koha servers installed from the Debian packages. Unpack
`koha-bridge-server-VERSION.tar.gz` on the new server before you import, then run
this with your Koha instance's name:

    sudo ./install.sh INSTANCE

It installs the settings helper and a sudo rule that lets the import plugin run
only that helper. It then shows you two lines to add to the site's Apache
configuration.

If an import has already prepared settings, you can check and apply them yourself:

    cd /usr/local/libexec/koha-bridge
    sudo ./apply_koha_bridge_configuration.py --check INSTANCE
    sudo ./apply_koha_bridge_configuration.py INSTANCE

The helper changes only the time zone, LDAP, CAS, Shibboleth and mail entries. It
refuses a proposal that touches anything else, and saves the previous
`koha-conf.xml` in `/var/lib/koha-bridge`.

## Build and release

This section is for developers. You don't need it to use the plugins.

    tests/run.sh    # check and test
    ./build.sh      # write the release files to dist/

To publish a release:

1. On GitHub, open **Actions**, choose **Build and release**, and click **Run
   workflow**.
2. Type the version, such as `v0.3.15`, and run it on `main`.

That one run sets the version in both plugins, tests and builds them, saves the
new version to `main`, and publishes the release with both `.kpz` files, the
server files and their checksums. It won't reuse a released version or go back
to an older one.

To add a new Koha version, run `tools/build_schema_families.py`. It downloads
Koha's published table lists and updates both plugins.

| Folder | Contents |
| --- | --- |
| `export/`, `import/` | The two plugins |
| `server/` | Settings helper, installer and Apache configuration |
| `tools/` | Version setter, and generator for the list of Koha versions |
| `tests/` | Tests |

## License

[GNU General Public License v3](LICENSE). Made by
[koha.pro](https://koha.pro) / Lightwave Library.
