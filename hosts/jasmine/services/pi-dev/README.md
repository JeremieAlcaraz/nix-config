# Pi distant, TUIOS et Starship sur Jasmine — infra#854

Pilote de développement **sur Jasmine CT157**, distinct du moteur de chat applicatif mimirelation#121. Déclaration `pilot.json`, dépendances Pi épinglées par `package-lock.json`, installation reproductible par `manage.py` depuis Marigold.

## Installation et contrôle

```bash
just jasmine-pi-dev                  # plan offline
just jasmine-pi-dev apply            # installation des outils et checkout isolé
just dev-shell jasmine apply         # profil Fish/Starship et outils interactifs
just dev-shell jasmine check         # empreintes, outils et complétion
just jasmine-pi-dev check            # versions, empreintes, profil, lien TUIOS
just jasmine-pi-dev start            # session persistante, aucun rejeu si elle existe
just jasmine-pi-dev smoke            # lecture package.json avec le vrai provider
```

`apply` installe Git/ripgrep/fd-find via APT Debian, Pi **1.4.0** via npm ci avec lock et scripts désactivés, Starship **1.27.0** avec SHA-256 de l’archive officielle, TUIOS **0.11.1** par son synchroniseur officiel puis vérification de l’empreinte binaire. Node **22.23.3** déjà installé est vérifié et réutilisé. L’installation vérifie que le PID/état du service MimiRelation reste identique.

Le checkout `/srv/jasmine-pi-dev/repo` est initialisé depuis un bundle de la branche main locale propre au commit déclaré ; il possède ses propres dépendances. Les prochains apply préservent ses commits/modifications. Aucun reset, nouvelle branche, push, suppression ou arrêt Mutagen. Une installation Pi partielle sans reçu refuse toute réinstallation automatique.

## Utilisation

Depuis Marigold :

```bash
just jasmine-pi-dev attach
```

`attach` ouvre le tunnel OpenSSH puis TUIOS. Pour rejoindre seulement le terminal : `tuios attach --host jasmine mimirelation-dev`. Le transport natif TUIOS ne crée pas le port forwarding OpenSSH ; la commande `attach` du manager le garantit avec une connexion dédiée et un ControlPath propre au pilote. Son alias SSH versionné est inclus dans la configuration du Mac et reste limité à `jasmine-pi-dev`. Les clés d’hôte Jasmine proviennent des métadonnées authentifiées Tailscale ; aucune désactivation de vérification d’hôte.

La session contient le shell Fish/Starship, `preview` et `pi`. Le profil interactif est déclaré dans `dev-shell.json` et installé par le gestionnaire commun [`ops/dev-shell`](../../../../ops/dev-shell/README.md) : `just dev-shell jasmine apply`, puis `just dev-shell jasmine check`. `c` et `cdm` rejoignent le checkout ; `pi` ouvre le profil distant. Suggestions, coloration et complétion sont natives à Fish ; `shell-help` liste les raccourcis et les touches fzf. Les nouveaux terminaux TUIOS passent de Bash à Fish uniquement en mode interactif, sans changement du shell de connexion ni redémarrage du daemon. Un terminal déjà ouvert conserve son processus ; utiliser `exec fish` dans un terminal libre pour le mettre à jour. Pi et les tâches restent sur Jasmine pendant les déconnexions SSH ou la fermeture du Mac. Les sessions Pi sont enregistrées sous `/srv/jasmine-pi-dev/sessions`. Cette persistance couvre la déconnexion ; les travaux en cours ne survivent pas à un redémarrage du conteneur.

Le tunnel du pilote déclare `LocalForward 127.0.0.1:5174 127.0.0.1:5174` : ouvrir **http://127.0.0.1:5174** pour voir le frontend du checkout distant avec hot reload. Il réutilise les seuls flags publics de Vite. **Cet aperçu frontend ne dispose pas de l’accès sécurisé aux données** : le backend actuel exige l’identité de Tailscale Serve sur l’origine canonique ; `/api/identity` renvoie 404 via cet aperçu. Aucune identité n’est forgée et aucune sécurité n’est désactivée. L’application complète reste disponible à son URL habituelle et utilise désormais ce checkout Git depuis la bascule infra#856.

L’agent SSH du Mac est transféré dans cette même connexion OpenSSH ; `tuios-link.sh --keep-forwarding` actualise une référence stable à son socket. Les seules clés copiées sont les clés d’hôte **publiques** de Gitea, déjà approuvées localement. Aucun accès Git authentifié n’est possible hors connexion sans un autre credential distant, qui n’est pas provisionné ici. Un push reste une action à autoriser normalement. Le profil pilote utilise root, comme l’accès Tailscale actuel ; il ne constitue pas une isolation des privilèges face au runtime. Les limites de développement sont explicites dans `context.md`.

## Skills et profil Pi

Découverte normale des skills du projet (`.pi/skills`, `.agents/skills`, et fichiers de contexte), après confiance lorsque Pi l’exige. Le seed MimiRelation n’en contient actuellement aucun. Ajouter les skills dans le dépôt puis utiliser `/reload` ; `/skill:<nom>` permet de les invoquer. Deux skills globaux portables sont sélectionnés dans `skills.json` et vérifiés par SHA-256 depuis le dépôt agents : `read-the-damn-docs` et `contextual-commit`. Le manager installe uniquement leur SKILL.md dans `/srv/jasmine-pi-dev/profile/skills` ; un changement de source exige la mise à jour explicite de l’empreinte. Pi conserve ses outils natifs, sans outil navigateur/MCP ajouté par ces textes. La lecture de documentation distante repose donc sur les capacités Bash et les URLs connues ; aucun moteur de recherche web du Mac n’est transporté. Les autres skills globaux restent à sélectionner selon leurs dépendances. Le harness complet du Mac n’est pas synchronisé.

Extensions/MCP/templates/thèmes sont désactivés pour le pilote. Clover `gpt-6-luna` est le seul modèle déclaré. La résolution de clé utilise le fichier Clover existant sur Jasmine ; aucune valeur n’est copiée ni mise en argv. Les tentatives automatiques et la compaction sont désactivées.

## Frontières et suite

- Ancien miroir : `/srv/mimirelation/repo`, conservé avec Mutagen en pause et non éditable directement.
- Développement : `/srv/jasmine-pi-dev/repo`, vrai Git, fichiers de travail et node_modules indépendants.
- Données durables existantes : `/var/lib/mimirelation/pb_data` ; aucune migration, copie ou restauration dans ce pilote.
- Backend canonique actif sur le checkout ; l’aperçu local ne franchit pas la frontière d’identité Tailscale.
- Publication Tailscale/Cloudflare, services et worker capture existants conservés.
- Le checkout, son Git, le travail non committé et les sessions/profil Pi disposent désormais d’une [sauvegarde Restic séparée](backup/README.md), tag `jasmine-workspace`, avec restauration isolée prouvée et timer toutes les 30 minutes. La sauvegarde PocketBase reste indépendante. Les dépendances, caches et credentials sont exclus. Ne pas supprimer le checkout local avant la bascule complète.

La bascule [infra#856](https://host.tailnet.example/jeremiealcaraz/infra/issues/856) est terminée, avec un [plan épinglé et un rollback explicite](cutover/README.md). Le contrôle navigateur HTTPS et le retrait du contrôleur Mutagen ont été vérifiés. Répliquer ensuite la recette pour MimiBook/MimiJob/MimiHome dans des opérations dédiées.
