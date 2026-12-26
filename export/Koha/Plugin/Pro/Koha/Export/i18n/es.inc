[%#
  Koha Bridge Export: page text, Spanish (español).
  Format: the Koha Advent 2020 "translate a plugin" method. default.inc
  (English) is read first, then the file for the staff member's Koha language
  on top, so any key left out here shows in English.
  Rules: one string per line in single quotes, \' for an apostrophe inside one,
  no HTML, and keep {placeholders} exactly as they are.
  DRAFT: machine-assisted, needs review by a native speaker.
-%]
[% T.import({
    superlibrarian       = 'Se necesita acceso de superbibliotecario.',
    reload               = 'Recargue la página e inténtelo de nuevo.',
    session_unavailable  = 'La seguridad de la sesión no está disponible. Recargue la página o pida a su administrador que compruebe el entorno del complemento.',
    title                = 'Exportación de Koha',
    heading              = 'Exportar Koha',
    intro                = 'Cree un único ZIP con todas las tablas oficiales de Koha y la configuración de origen, incluidas la contraseña de la base de datos y las claves de cifrado. Mantenga el ZIP en privado. Los datos y la configuración de origen solo se leen. Los documentos subidos y otros archivos de la biblioteca van aparte.',
    storage_unavailable  = 'El almacenamiento privado de exportación no está disponible o está ocupado.',
    start_failed         = 'No se pudo iniciar la exportación. Compruebe el almacenamiento privado y el cliente de volcado nativo de MariaDB.',
    zip_unavailable      = 'La exportación terminada no está disponible.',
    creating             = 'Creando la exportación. Puede salir de esta página y volver más tarde.',
    sql_read             = 'SQL leído: {bytes} bytes.',
    ready                = 'La exportación está lista. {tables} tablas; {bytes} bytes.',
    items_included       = 'Elementos opcionales incluidos: {items}.',
    items_none           = 'ninguno',
    nontransactional     = 'Algunas tablas usan un almacenamiento no transaccional. Su contenido se leyó en vivo sin bloquear las tablas, así que los cambios simultáneos pueden reflejarse en momentos distintos. Queda anotado en el ZIP para revisarlo en el destino.',
    download             = 'Descargar ZIP',
    create               = 'Crear exportación',
    create_fresh         = 'Crear una exportación nueva',
    failed               = 'La exportación anterior no terminó: {error}.',
    failed_during        = 'La exportación anterior no terminó: {error} (durante {phase}).',
    diagnostic           = 'Diagnóstico del proceso:',
    unsupported          = 'Este servidor indica la versión {version} de la base de datos de Koha. Su referencia oficial de tablas no viene con este exportador. Familias de versiones admitidas: {families}. Hay que actualizar el exportador con la referencia oficial correspondiente antes de volver a intentarlo.',
    unknown              = 'desconocida',
    items_legend         = 'Elementos opcionales que llevar',
    items_intro          = 'Los datos de la biblioteca y los ajustes guardados en la base de datos de Koha se incluyen siempre. Marque qué más debe llevar el ZIP.',
    items_note           = 'Salvo las imágenes de plantilla, estos ajustes se guardan en el archivo {file} de este servidor. La importación los prepara y los archivos de servidor opcionales de Koha Bridge los aplican en el servidor nuevo. Sin los archivos de servidor, configúrelos allí a mano. Las imágenes de plantilla también necesitan los archivos de servidor para mostrarse.',
    state_on             = 'Configurado en este servidor',
    state_off            = 'Rellenado, pero desactivado',
    state_default        = 'Valor predeterminado de Koha',
    state_none           = 'Sin configurar en este servidor',
    state_found          = 'Encontradas en este servidor',
    image_files          = '{count} archivos',
    item_timezone        = 'Zona horaria',
    item_ldap            = 'Acceso con LDAP',
    item_shibboleth      = 'Acceso con Shibboleth',
    item_cas             = 'Ajustes de acceso CAS de koha-conf.xml',
    item_smtp            = 'Servidor de correo predeterminado',
    item_template_images = 'Imágenes de plantilla',
}) %]
