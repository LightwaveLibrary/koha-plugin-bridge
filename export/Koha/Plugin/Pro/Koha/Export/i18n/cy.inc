[%#
  Koha Bridge Export: page text, Welsh (Cymraeg).
  Format: the Koha Advent 2020 "translate a plugin" method. default.inc
  (English) is read first, then the file for the staff member's Koha language
  on top, so any key left out here shows in English.
  Rules: one string per line in single quotes, \' for an apostrophe inside one,
  no HTML, and keep {placeholders} exactly as they are.
  DRAFT: machine-assisted, needs review by a native speaker.
-%]
[% T.import({
    superlibrarian       = 'Mae angen mynediad uwch-lyfrgellydd.',
    reload               = 'Ail-lwythwch y dudalen a rhowch gynnig arall arni.',
    session_unavailable  = 'Nid yw diogelwch y sesiwn ar gael. Ail-lwythwch y dudalen neu gofynnwch i’ch gweinyddwr wirio amgylchedd yr ategyn.',
    title                = 'Allforio Koha',
    heading              = 'Allforio Koha',
    intro                = 'Crëwch un ZIP sy’n cynnwys holl dablau swyddogol Koha a ffurfweddiad y ffynhonnell, gan gynnwys cyfrinair y gronfa ddata a’r allweddi amgryptio. Cadwch y ZIP yn breifat. Dim ond darllen data a ffurfweddiad y ffynhonnell a wneir. Mae dogfennau a uwchlwythwyd ac asedau eraill y llyfrgell ar wahân.',
    storage_unavailable  = 'Nid yw’r storfa allforio breifat ar gael, neu mae’n brysur.',
    start_failed         = 'Methu cychwyn yr allforio. Gwiriwch y storfa breifat a chleient dympio brodorol MariaDB.',
    zip_unavailable      = 'Nid yw’r allforiad gorffenedig ar gael.',
    creating             = 'Wrthi’n creu eich allforiad. Gallwch adael y dudalen hon a dychwelyd yn nes ymlaen.',
    sql_read             = 'SQL a ddarllenwyd: {bytes} beit.',
    ready                = 'Mae eich allforiad yn barod. {tables} tabl; {bytes} beit.',
    items_included       = 'Eitemau dewisol a gynhwyswyd: {items}.',
    items_none           = 'dim',
    nontransactional     = 'Mae rhai tablau’n defnyddio storfa anhrafodaethol. Darllenwyd eu cynnwys byw heb gloi’r tablau, felly gall newidiadau cydamserol ymddangos ar adegau gwahanol. Cofnodir hyn yn y ZIP i’w adolygu ar y gweinydd newydd.',
    download             = 'Lawrlwytho’r ZIP',
    create               = 'Creu allforiad',
    create_fresh         = 'Creu allforiad newydd',
    failed               = 'Ni chwblhawyd yr allforiad blaenorol: {error}.',
    failed_during        = 'Ni chwblhawyd yr allforiad blaenorol: {error} (yn ystod {phase}).',
    diagnostic           = 'Diagnosteg y broses:',
    unsupported          = 'Mae’r gweinydd hwn yn nodi fersiwn {version} o gronfa ddata Koha. Nid yw ei rhestr swyddogol o dablau wedi’i chynnwys gyda’r allforiwr hwn. Teuluoedd fersiynau a gefnogir: {families}. Rhaid diweddaru’r allforiwr gyda’r rhestr swyddogol gyfatebol cyn rhoi cynnig arall arni.',
    unknown              = 'anhysbys',
    items_legend         = 'Eitemau dewisol i’w trosglwyddo',
    items_intro          = 'Mae data’r llyfrgell a’r gosodiadau a gedwir yng nghronfa ddata Koha bob amser yn cael eu cynnwys. Ticiwch beth arall y dylai’r ZIP ei gario.',
    items_note           = 'Heblaw am ddelweddau’r templedi, cedwir y rhain yn ffeil {file} y gweinydd hwn. Mae’r mewnforio’n eu paratoi, ac mae ffeiliau gweinydd dewisol Koha Bridge yn eu rhoi ar waith ar y gweinydd newydd. Heb y ffeiliau gweinydd, gosodwch nhw yno â llaw. Mae angen y ffeiliau gweinydd hefyd er mwyn i ddelweddau’r templedi ymddangos.',
    state_on             = 'Wedi’i osod ar y gweinydd hwn',
    state_off            = 'Wedi’i lenwi, ond wedi’i ddiffodd',
    state_default        = 'Rhagosodiad Koha',
    state_none           = 'Heb ei osod ar y gweinydd hwn',
    state_found          = 'Wedi’u canfod ar y gweinydd hwn',
    image_files          = '{count} ffeil',
    item_timezone        = 'Cylchfa amser',
    item_ldap            = 'Mewngofnodi LDAP',
    item_shibboleth      = 'Mewngofnodi Shibboleth',
    item_cas             = 'Gosodiadau mewngofnodi CAS o koha-conf.xml',
    item_smtp            = 'Gweinydd e-bost rhagosodedig',
    item_template_images = 'Delweddau’r templedi',
}) %]
