[%#
  Koha Bridge Export: page text, French (français).
  Format: the Koha Advent 2020 "translate a plugin" method. default.inc
  (English) is read first, then the file for the staff member's Koha language
  on top, so any key left out here shows in English.
  Rules: one string per line in single quotes, \' for an apostrophe inside one,
  no HTML, and keep {placeholders} exactly as they are.
  DRAFT: machine-assisted, needs review by a native speaker.
-%]
[% T.import({
    superlibrarian       = 'Accès superbibliothécaire requis.',
    reload               = 'Rechargez la page et réessayez.',
    session_unavailable  = 'La sécurité de la session n’est pas disponible. Rechargez la page ou demandez à votre administrateur de vérifier l’environnement du plugin.',
    title                = 'Exportation de Koha',
    heading              = 'Exporter Koha',
    intro                = 'Créez un seul ZIP contenant toutes les tables officielles de Koha et la configuration source, y compris le mot de passe de la base de données et les clés de chiffrement. Gardez ce ZIP confidentiel. Les données et la configuration source sont seulement lues. Les documents téléversés et les autres fichiers de la bibliothèque sont à part.',
    storage_unavailable  = 'Le stockage privé des exportations est indisponible ou occupé.',
    start_failed         = 'L’exportation n’a pas pu démarrer. Vérifiez le stockage privé et le client de sauvegarde natif de MariaDB.',
    zip_unavailable      = 'L’exportation terminée est indisponible.',
    creating             = 'Création de votre exportation. Vous pouvez quitter cette page et revenir plus tard.',
    sql_read             = 'SQL lu : {bytes} octets.',
    ready                = 'Votre exportation est prête. {tables} tables ; {bytes} octets.',
    items_included       = 'Éléments facultatifs inclus : {items}.',
    items_none           = 'aucun',
    nontransactional     = 'Certaines tables utilisent un stockage non transactionnel. Leur contenu a été lu en direct sans verrouiller les tables : des modifications simultanées peuvent donc y apparaître à des moments différents. C’est noté dans le ZIP pour vérification sur le serveur de destination.',
    download             = 'Télécharger le ZIP',
    create               = 'Créer l’exportation',
    create_fresh         = 'Créer une nouvelle exportation',
    failed               = 'L’exportation précédente ne s’est pas terminée : {error}.',
    failed_during        = 'L’exportation précédente ne s’est pas terminée : {error} (pendant {phase}).',
    diagnostic           = 'Diagnostic du processus :',
    unsupported          = 'Ce serveur indique la version {version} de la base de données Koha. Sa liste officielle de tables n’est pas fournie avec cet exportateur. Familles de versions prises en charge : {families}. L’exportateur doit être mis à jour avec la liste officielle correspondante avant de réessayer.',
    unknown              = 'inconnue',
    items_legend         = 'Éléments facultatifs à transférer',
    items_intro          = 'Les données de la bibliothèque et les réglages conservés dans la base de données de Koha sont toujours inclus. Cochez ce que le ZIP doit contenir en plus.',
    items_note           = 'À part les images des modèles, ces réglages se trouvent dans le fichier {file} de ce serveur. L’importation les prépare, et les fichiers serveur facultatifs de Koha Bridge les appliquent sur le nouveau serveur. Sans les fichiers serveur, saisissez-les là-bas à la main. Les images des modèles ont aussi besoin des fichiers serveur pour s’afficher.',
    state_on             = 'Défini sur ce serveur',
    state_off            = 'Rempli, mais désactivé',
    state_default        = 'Valeur par défaut de Koha',
    state_none           = 'Non défini sur ce serveur',
    state_found          = 'Trouvées sur ce serveur',
    image_files          = '{count} fichiers',
    item_timezone        = 'Fuseau horaire',
    item_ldap            = 'Connexion LDAP',
    item_shibboleth      = 'Connexion Shibboleth',
    item_cas             = 'Réglages de connexion CAS de koha-conf.xml',
    item_smtp            = 'Serveur de messagerie par défaut',
    item_template_images = 'Images des modèles',
}) %]
