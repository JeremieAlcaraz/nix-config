# Profil scraping migré sur Browallia

Le 29 octobre 2026, le profil `~/data/browser/profiles/scraping` du Mac a été copié, testé sous Linux puis activé dans `/var/lib/browser-platform/profiles/scraping` sur Browallia, sur demande explicite de Jérémie. Le profil source Mac reste conservé.

## Vérifications avant activation

- Le profil Linux initial, son trousseau, la configuration et une copie SQLite cohérente du Broker ont été archivés après arrêt des services et contrôle d’absence de leases actives ou cleanup incomplet.
- L’archive a été transférée sur le Mac, sauvegardée dans le dépôt Restic existant, récupérée depuis le snapshot exact `dc28b2d99fa41739881cb08d9f854c4115b69600fb44d9305a7c3b07ff2ca8b4`, puis vérifiée par empreinte, métadonnées Chrome, présence du trousseau et intégrité SQLite.
- Chrome Linux est passé de `154.0.8037.57` à `156.0.8078.73`, depuis le dépôt officiel Google. Le profil Mac avait été ouvert avec Chrome `156.0.8078.49` ; il n’a pas été ouvert avec l’ancienne version Linux.
- La copie de migration exclut les caches reconstructibles et verrous. Les liens symboliques Mac ont été consignés dans un manifeste privé sans être matérialisés sous Linux.
- Les 7 050 fichiers importés ont été comparés en taille et SHA-256 avant ouverture ; les bases contrôlées ont passé `integrity_check`.
- Une instance Chrome headless isolée sur loopback `9224` a démarré avec la copie ; elle a été arrêtée proprement avant activation. Quatre répertoires d’extensions étaient présents ; leur présence n’est pas une preuve que chaque extension fonctionne sous Linux.

## Activation

L’activation a vérifié le Broker idle, préparé une seconde copie du profil testé, arrêté Broker puis GUI, contrôlé l’arrêt de Chrome et conservé l’ancien profil sous `/var/lib/browser-platform/profiles/scraping-pre-migration-20261029`. La copie testée reste également dans le répertoire privé de migration. Aucun mélange de bases n’a été réalisé.

Le lanceur `start-chrome.sh` refuse désormais un profil sans `Local State` ou `Default`, au lieu de créer silencieusement un profil vide. Après activation, les deux services ont redémarré et CDP `9222` a annoncé Chrome `156.0.8078.73`.

Après activation, un second point de récupération a été créé depuis le nouveau profil et le trousseau Linux : snapshot Restic `2954e28cc8895d258c3cf32e920f9bf50c5e71da86a5bf29f910bd5221b80a66`. Son archive a été restaurée, comparée par SHA-256 et extraite en isolation : 8 134 fichiers réguliers, SQLite et métadonnées Chrome valides, trousseau présent. Ce nombre inclut les autres sources du point de récupération et les fichiers créés par Chrome au démarrage ; il ne représente pas le nombre de fichiers du seul import.

Après cette seconde sauvegarde, GUI et Broker sont actifs, une fenêtre Chrome est présente sur `:0`, le GUI répond HTTP 401 sans identifiants (authentification attendue), et le healthcheck Broker répond HTTP 200. Ces contrôles n’attestent pas une connexion à un site tiers ni une inspection visuelle automatisée. Le contrôle automatique des commandes a refusé les diagnostics `tailscale ssh --help` et `ssh -G browallia` préparant l’inspection navigateur, car ces options ne pouvaient pas être analysées statiquement.

Les manifestes Native Messaging réguliers provenant du Mac sont conservés sous `NativeMessagingHosts.mac-preserved` ; leurs exécutables macOS ne sont pas utilisables sur Linux. Le trousseau Linux existant reste en place.

Les scripts et reçus d’exécution restent privés dans `~/data/browser/recovery/browallia` sur le Mac et `/var/lib/browser-platform-migration/20261029` sur Browallia. Ne pas les publier : ils peuvent contenir des chemins et métadonnées privés. Ne jamais rejouer une activation ; commencer par lire le journal `cutover.json` et l’état des services.

## Limites et suite

La copie d’un profil ne transfère pas automatiquement les clés du trousseau macOS. Les connexions aux sites, mots de passe enregistrés et extensions liées au Mac doivent être vérifiés dans la GUI ; certaines reconnexions sont nécessaires. Aucun export déchiffré des cookies, mots de passe ou clés n’a été effectué.

Cette migration et ses points de récupération ponctuels ne certifient pas la sauvegarde automatique #813 : timer, rétention, check complet, récupération de service et reboot restent à terminer. Le routage IA et les garanties de Recipe Authoring restent des étapes distinctes ; cette migration ne les active pas.

## Références

- [Chromium — User Data Storage](https://chromium.googlesource.com/chromium/src/+/main/docs/user_data_storage.md) : compatibilité des versions.
- [Chromium — Security FAQ](https://github.com/chromium/chromium/blob/main/docs/security/faq.md) : chiffrement des secrets par le système.
- [Sauvegarde et récupération](README.md).
