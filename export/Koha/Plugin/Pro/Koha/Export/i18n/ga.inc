[%#
  Koha Bridge Export: page text, Irish (Gaeilge).
  Format: the Koha Advent 2020 "translate a plugin" method. default.inc
  (English) is read first, then the file for the staff member's Koha language
  on top, so any key left out here shows in English.
  Rules: one string per line in single quotes, \' for an apostrophe inside one,
  no HTML, and keep {placeholders} exactly as they are.
  DRAFT: machine-assisted, needs review by a native speaker.
-%]
[% T.import({
    superlibrarian       = 'Tá rochtain sárleabharlannaí ag teastáil.',
    reload               = 'Athlódáil an leathanach agus bain triail eile as.',
    session_unavailable  = 'Níl slándáil an tseisiúin ar fáil. Athlódáil an leathanach nó iarr ar do riarthóir timpeallacht an bhreiseáin a sheiceáil.',
    title                = 'Easpórtáil Koha',
    heading              = 'Easpórtáil Koha',
    intro                = 'Cruthaigh ZIP amháin ina bhfuil gach tábla oifigiúil de chuid Koha agus cumraíocht na foinse, lena n-áirítear pasfhocal an bhunachair sonraí agus na heochracha criptiúcháin. Coinnigh an ZIP príobháideach. Ní dhéantar ach sonraí agus cumraíocht na foinse a léamh. Tá doiciméid uaslódáilte agus sócmhainní eile na leabharlainne ar leithligh.',
    storage_unavailable  = 'Níl stóras príobháideach na heaspórtála ar fáil, nó tá sé gnóthach.',
    start_failed         = 'Níorbh fhéidir an easpórtáil a thosú. Seiceáil an stóras príobháideach agus cliant dumpála dúchasach MariaDB.',
    zip_unavailable      = 'Níl an easpórtáil chríochnaithe ar fáil.',
    creating             = 'D’easpórtáil á cruthú. Is féidir leat an leathanach seo a fhágáil agus filleadh níos déanaí.',
    sql_read             = 'SQL léite: {bytes} beart.',
    ready                = 'Tá d’easpórtáil réidh. {tables} tábla; {bytes} beart.',
    items_included       = 'Míreanna roghnacha san áireamh: {items}.',
    items_none           = 'ceann ar bith',
    nontransactional     = 'Úsáideann roinnt táblaí stóras neamh-idirbheartach. Léadh a n-ábhar beo gan na táblaí a ghlasáil, mar sin d’fhéadfadh athruithe comhuaineacha a bheith le feiceáil ag amanna éagsúla. Tá sé seo taifeadta sa ZIP lena athbhreithniú ar an bhfreastalaí nua.',
    download             = 'Íoslódáil an ZIP',
    create               = 'Cruthaigh easpórtáil',
    create_fresh         = 'Cruthaigh easpórtáil nua',
    failed               = 'Níor críochnaíodh an easpórtáil roimhe seo: {error}.',
    failed_during        = 'Níor críochnaíodh an easpórtáil roimhe seo: {error} (le linn {phase}).',
    diagnostic           = 'Diagnóisic an phróisis:',
    unsupported          = 'Tuairiscíonn an freastalaí seo leagan {version} de bhunachar sonraí Koha. Níl a liosta oifigiúil táblaí san áireamh leis an easpórtálaí seo. Teaghlaigh leaganacha a dtacaítear leo: {families}. Ní mór an t-easpórtálaí a nuashonrú leis an liosta oifigiúil comhfhreagrach sula mbaintear triail eile as.',
    unknown              = 'anaithnid',
    items_legend         = 'Míreanna roghnacha le tabhairt anonn',
    items_intro          = 'Bíonn sonraí na leabharlainne agus na socruithe a choinnítear i mbunachar sonraí Koha san áireamh i gcónaí. Cuir tic le haon rud eile ba chóir a bheith sa ZIP.',
    items_note           = 'Seachas íomhánna na dteimpléad, coinnítear iad seo i gcomhad {file} an fhreastalaí seo. Ullmhaíonn an iompórtáil iad, agus cuireann comhaid freastalaí roghnacha Koha Bridge i bhfeidhm iad ar an bhfreastalaí nua. Gan na comhaid freastalaí, socraigh ansin iad de láimh. Tá na comhaid freastalaí ag teastáil freisin chun go dtaispeánfar íomhánna na dteimpléad.',
    state_on             = 'Socraithe ar an bhfreastalaí seo',
    state_off            = 'Líonta isteach, ach múchta',
    state_default        = 'Réamhshocrú Koha',
    state_none           = 'Gan socrú ar an bhfreastalaí seo',
    state_found          = 'Aimsithe ar an bhfreastalaí seo',
    image_files          = '{count} comhad',
    item_timezone        = 'Crios ama',
    item_ldap            = 'Logáil isteach LDAP',
    item_shibboleth      = 'Logáil isteach Shibboleth',
    item_cas             = 'Socruithe logála isteach CAS ó koha-conf.xml',
    item_smtp            = 'Freastalaí ríomhphoist réamhshocraithe',
    item_template_images = 'Íomhánna na dteimpléad',
}) %]
