# Préparation du profil scraping sur Browallia

État : préparation locale ; aucune copie du profil Mac vers Browallia ni activation distante réalisée par cette procédure.

## Constats vérifiés

- Chrome distant utilise `/var/lib/browser-platform/profiles/scraping` ; c’est le profil Linux créé lors du provisioning, distinct du profil du Mac.
- Source locale : `~/data/browser/profiles/scraping`.
- Navigateur distant observé : Chrome `154.0.8037.57`.
- Le profil source a été ouvert sur le Mac avec Chrome `156.0.8078.49`.
- Le cache APT distant annonce `156.0.8078.73-1` comme candidat dans le dépôt officiel Google. Cette observation doit être relue avant installation ; aucun upgrade effectué.
- Services actifs : `browser-gui.service` et `browser-broker.service`.
- Browallia ne possède actuellement ni commande Restic ni commande rclone ; l’automatisation de #813 n’est pas configurée.

## Ordre d’exécution

1. Créer une récupération cohérente du profil Linux actuel, de son trousseau, de la configuration et de la base Broker. Prouver la récupération depuis le stockage chiffré avant tout remplacement.
2. Aligner Chrome distant sur une version compatible avec le profil source, après sauvegarde. Le script GUI complet n’est pas un outil de mise à jour ciblée : il réinstalle d’autres composants et redémarre la GUI.
3. Copier le profil source arrêté dans une destination privée de test. Préserver le profil source sur le Mac et le profil Linux existant.
4. Tester une copie isolée avec la version Linux compatible ; contrôler les données et extensions sans publier leur contenu. Les liens Native Messaging et chemins d’extensions locaux au Mac doivent être adaptés séparément.
5. Activer le profil distant après revue de l’essai et vérification des écrivains. Préserver toute écriture récente ; aucun mélange automatique de bases Chrome.
6. Vérifier le profil dans la GUI Tailscale avec l’utilisateur, puis les possibilités réelles du Broker avant de changer le routage Pi.

Les secrets et cookies protégés par le trousseau macOS ne bénéficient d’aucune garantie de portabilité vers Linux. Les reconnexions se feront dans la GUI Browallia. Aucun export déchiffré des cookies, mots de passe ou clés n’est prévu.

## Point de récupération ponctuel préparé

- `prepare-recovery.py` : cible fixe Browallia, refus de leases actives ou cleanup incomplet, arrêt Broker puis GUI, contrôle d’arrêt, sauvegarde SQLite par l’API backup pour intégrer le WAL, archive de sources fixes, reprise des services arrêtés, empreinte SHA-256.
- `recovery-point.py` : plan sans effet par défaut ; l’exécution transmet le script distant, copie l’archive via SSH dans `~/data/browser/recovery/browallia`, vérifie son empreinte, la sauvegarde avec les accès Restic existants du Mac, restaure l’archive depuis le snapshot exact et valide les fichiers en isolation.
- Les liens sont conservés dans l’archive et décrits dans un manifeste privé lors du test ; ils ne sont pas matérialisés dans le staging. Les données régulières sont extraites sans suivre les liens.
- Les credentials et trousseaux sont sensibles : archives, reçus et fichiers restaurés restent privés, hors Git. Aucun credential de sauvegarde n’est envoyé à Browallia.
- Sept tests synthétiques passent : leases, cleanup, restauration SQLite, refus des traversées de chemin et doublons, conservation des liens sous forme de manifeste.

Cette procédure ponctuelle ne certifie pas #813 : le timer, la rétention, l’intégrité complète des packs, le lancement du Chrome restauré, le smoke authentifié et le reboot restent à valider. L’inventaire conserve `backup.configured: false`.

## Blocage d’exécution observé

Le contrôle automatique Pi a refusé le diagnostic SQLite distant exécuté via Python : règle `non-lavender-remote-shell`, raison `Remote interpreter or unresolved script requires inspection`. Il n’a pas établi d’opération Android ; il exige une inspection du script distant. Aucun autre transport n’a été utilisé pour contourner ce refus. Les scripts préparés n’ont pas été exécutés sur Browallia. La prochaine exécution distante nécessite une voie d’inspection/revue autorisée par ce contrôle.

## Références

- [Chromium — User Data Storage](https://chromium.googlesource.com/chromium/src/+/main/docs/user_data_storage.md) : limites de rétrocompatibilité.
- [Chromium — Security FAQ](https://chromium.googlesource.com/chromium/src/+/main/docs/security/faq.md) : protection des secrets par le système d’exploitation.
- [Runbook Browallia](../../../runbook.md).
