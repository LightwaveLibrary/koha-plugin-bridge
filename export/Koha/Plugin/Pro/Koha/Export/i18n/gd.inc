[%#
  Koha Bridge Export: page text, Scottish Gaelic (Gàidhlig).
  Format: the Koha Advent 2020 "translate a plugin" method. default.inc
  (English) is read first, then the file for the staff member's Koha language
  on top, so any key left out here shows in English.
  Rules: one string per line in single quotes, \' for an apostrophe inside one,
  no HTML, and keep {placeholders} exactly as they are.
  DRAFT: machine-assisted, needs review by a native speaker.
-%]
[% T.import({
    superlibrarian       = 'Tha feum air cead àrd-leabharlannaiche.',
    reload               = 'Ath-luchdaich an duilleag is feuch ris a-rithist.',
    session_unavailable  = 'Chan eil tèarainteachd an t-seisein ri fhaighinn. Ath-luchdaich an duilleag no iarr air an rianaire agad àrainneachd a’ phlugain a sgrùdadh.',
    title                = 'Às-phortadh Koha',
    heading              = 'Às-phortaich Koha',
    intro                = 'Cruthaich aon ZIP anns a bheil a h-uile clàr-dàta oifigeil aig Koha agus rèiteachadh an tùis, a’ gabhail a-steach facal-faire an stòir-dhàta agus na h-iuchraichean crioptachaidh. Cùm an ZIP prìobhaideach. Cha tèid ach leughadh a dhèanamh air dàta is rèiteachadh an tùis. Tha sgrìobhainnean a chaidh a luchdadh suas agus stuthan eile an leabharlainn air leth.',
    storage_unavailable  = 'Chan eil stòras prìobhaideach an às-phortaidh ri fhaighinn, no tha e trang.',
    start_failed         = 'Cha b’ urrainn dhan às-phortadh tòiseachadh. Thoir sùil air an stòras phrìobhaideach agus air cliant dumpaidh dùthchasach MariaDB.',
    zip_unavailable      = 'Chan eil an às-phortadh deiseil ri fhaighinn.',
    creating             = 'A’ cruthachadh an às-phortaidh agad. Faodaidh tu an duilleag seo fhàgail is tilleadh uaireigin eile.',
    sql_read             = 'SQL air a leughadh: {bytes} baidht.',
    ready                = 'Tha an às-phortadh agad deiseil. Clàran-dàta: {tables}; meud: {bytes} baidht.',
    items_included       = 'Nithean roghainneil a chaidh a ghabhail a-steach: {items}.',
    items_none           = 'chan eil gin',
    nontransactional     = 'Tha cuid de chlàran-dàta a’ cleachdadh stòras neo-ghnìomhachais. Chaidh an t-susbaint bheò aca a leughadh gun na clàran a ghlasadh, mar sin dh’fhaodadh atharraichean co-aimsireil nochdadh aig amannan eadar-dhealaichte. Tha seo air a chlàradh san ZIP airson sgrùdadh air an fhrithealaiche ùr.',
    download             = 'Luchdaich a-nuas an ZIP',
    create               = 'Cruthaich às-phortadh',
    create_fresh         = 'Cruthaich às-phortadh ùr',
    failed               = 'Cha deach an t-às-phortadh roimhe a choileanadh: {error}.',
    failed_during        = 'Cha deach an t-às-phortadh roimhe a choileanadh: {error} (rè {phase}).',
    diagnostic           = 'Diagnosachd a’ phròiseis:',
    unsupported          = 'Tha am frithealaiche seo ag aithris tionndadh {version} de stòr-dàta Koha. Chan eil an liosta oifigeil de chlàran-dàta aige an cois an às-phortaiche seo. Teaghlaichean thionndaidhean ris a bheil taic: {families}. Feumar an t-às-phortaiche ùrachadh leis an liosta oifigeil iomchaidh mus fheuch thu ris a-rithist.',
    unknown              = 'neo-aithnichte',
    items_legend         = 'Nithean roghainneil ri thoirt a-null',
    items_intro          = 'Bidh dàta an leabharlainn agus na roghainnean a tha air an cumail ann an stòr-dàta Koha air an gabhail a-steach an-còmhnaidh. Cuir strìochag ri rud sam bith eile a bu chòir a bhith san ZIP.',
    items_note           = 'A bharrachd air dealbhan nan teamplaidean, tha iad seo air an cumail san fhaidhle {file} air an fhrithealaiche seo. Ullaichidh an t-ion-phortadh iad, agus cuiridh faidhlichean frithealaiche roghainneil Koha Bridge an sàs iad air an fhrithealaiche ùr. Às aonais nam faidhlichean frithealaiche, suidhich an sin iad le làimh. Tha feum air na faidhlichean frithealaiche cuideachd mus nochd dealbhan nan teamplaidean.',
    state_on             = 'Air a shuidheachadh air an fhrithealaiche seo',
    state_off            = 'Air a lìonadh a-steach, ach dheth',
    state_default        = 'Bun-roghainn Koha',
    state_none           = 'Gun suidheachadh air an fhrithealaiche seo',
    state_found          = 'Air an lorg air an fhrithealaiche seo',
    image_files          = 'faidhlichean: {count}',
    item_timezone        = 'Roinn-tìde',
    item_ldap            = 'Clàradh a-steach LDAP',
    item_shibboleth      = 'Clàradh a-steach Shibboleth',
    item_cas             = 'Roghainnean clàraidh a-steach CAS o koha-conf.xml',
    item_smtp            = 'Frithealaiche puist bunaiteach',
    item_template_images = 'Dealbhan nan teamplaidean',
}) %]
