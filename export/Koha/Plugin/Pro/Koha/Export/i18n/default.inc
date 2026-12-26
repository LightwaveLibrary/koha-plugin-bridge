[%#
  Koha Bridge Export: page text, English, the default.
  Format: the Koha Advent 2020 "translate a plugin" method. default.inc
  (English) is read first, then the file for the staff member's Koha language
  on top, so any key left out here shows in English.
  Rules: one string per line in single quotes, \' for an apostrophe inside one,
  no HTML, and keep {placeholders} exactly as they are.
-%]
[% T = {
    superlibrarian       = 'Superlibrarian access required.',
    reload               = 'Reload the page and try again.',
    session_unavailable  = 'Session security is unavailable. Reload the page or ask your administrator to check the plugin environment.',
    title                = 'Koha export',
    heading              = 'Export Koha',
    intro                = 'Create one ZIP containing all official Koha tables and the source configuration, including the database password and encryption keys. Keep the ZIP private. Source data and configuration are read only. Uploaded documents and other library assets are separate.',
    storage_unavailable  = 'Private export storage is unavailable or busy.',
    start_failed         = 'Export could not start. Check private storage and the native MariaDB dump client.',
    zip_unavailable      = 'The completed export is unavailable.',
    creating             = 'Creating your export. You can leave this page and return later.',
    sql_read             = 'SQL read: {bytes} bytes.',
    ready                = 'Your export is ready. {tables} tables; {bytes} bytes.',
    items_included       = 'Optional items included: {items}.',
    items_none           = 'none',
    nontransactional     = 'Some tables use nontransactional storage. Their live contents were read without adding table locks, so concurrent changes may be reflected at different times. This is recorded in the ZIP for destination review.',
    download             = 'Download ZIP',
    create               = 'Create export',
    create_fresh         = 'Create fresh export',
    failed               = 'Previous export did not complete: {error}.',
    failed_during        = 'Previous export did not complete: {error} (during {phase}).',
    diagnostic           = 'Worker diagnostic:',
    unsupported          = 'This server reports Koha database version {version}. Its official table reference is not bundled with this exporter. Supported release families: {families}. The exporter must be updated with the matching official reference before retrying.',
    unknown              = 'unknown',
    items_legend         = 'Optional items to bring across',
    items_intro          = 'Library data and the settings kept in Koha\'s database are always included. Tick what else the ZIP should carry.',
    items_note           = 'Apart from template images, these are kept in this server\'s {file} file. The import prepares them, and the optional Koha Bridge server files apply them on the new server. Without the server files, set them there by hand. Template images also need the server files to show.',
    state_on             = 'Set on this server',
    state_off            = 'Filled in, but turned off',
    state_default        = 'Koha default',
    state_none           = 'Not set on this server',
    state_found          = 'Found on this server',
    image_files          = '{count} files',
    item_timezone        = 'Time zone',
    item_ldap            = 'LDAP login',
    item_shibboleth      = 'Shibboleth login',
    item_cas             = 'CAS login settings from koha-conf.xml',
    item_smtp            = 'Default mail server',
    item_template_images = 'Template images',
} %]
