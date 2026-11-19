# Beeper Server local pour Hermes — #899

Le serveur s’exécute nativement sur Hyacinth (Crocus CT113). `beeper-cli` utilise
son API sur `127.0.0.1:23373`. Marigold n’est pas un fournisseur de cette
intégration. Les messages et les sessions ne sont jamais une preuve publique.

Versions et SHA : `ops/agent-tools/release.json`. Le contrôleur installe le client
Linux officiel, puis installe **l’archive serveur épinglée** (URL de la version,
SHA512 vérifié avant extraction) dans la disposition du CLI
(`.beeper/apps/server/<canal>-<version>/beeper-server`, lien `.beeper/bin/beeper-server`,
`installations.json`), puis déclare la cible avec `beeper targets add server`.
`beeper install server` n’est plus utilisé (infra#901) : il prend toujours la dernière
version du feed et n’a pas d’option de version, ce qui rendait une reconstruction
impossible dès que Beeper publiait une nouvelle version. Monter de version = changer
le pin dans `release.json` (version, URL, SHA512 lus dans le feed) et le tester.
Une archive différente, des restes d’une installation ou une installation
interrompue bloquent la suite : aucun upgrade, suppression ou replay automatique.

```sh
python3 ops/agent-tools/manage.py prepare beeper-cli
just capabilities plan hyacinth --capability beeper-cli --observed > /tmp/hyacinth-beeper-cli-plan.json
just capabilities apply hyacinth --capability beeper-cli --plan-file /tmp/hyacinth-beeper-cli-plan.json --plan-sha256 <sha256-du-plan>
just capabilities plan hyacinth --capability beeper-server --observed > /tmp/hyacinth-beeper-server-plan.json
just capabilities apply hyacinth --capability beeper-server --plan-file /tmp/hyacinth-beeper-server-plan.json --plan-sha256 <sha256-du-plan>
```

L’application crée `beeper-server.service`, sans l’activer ni redémarrer Hermes.
L’activation distincte utilise `systemctl enable --now beeper-server.service`
sur Hyacinth après validation de l’unité. Le service impose le bind loopback,
`UMask=0077`, un système de fichiers protégé et une écriture limitée à son état.
Le wrapper `/usr/local/bin/beeper` sélectionne le répertoire du serveur local.

État durable et privé : `/var/lib/hermes-integrations/beeper`, contenant le
répertoire `.beeper`, les métadonnées, les sessions et le profil serveur.
Les exécutables installés sont contrôlés par reçu ; les données du profil ne
sont pas réécrites par une deuxième convergence.

## Connexion

La connexion suit le parcours headless officiel `auth email start` puis
`auth email response`, et la vérification du nouvel appareil depuis un appareil
déjà connecté. Elle nécessite l’adresse du compte existant et un code récent.
La création d’un compte, l’acceptation de nouvelles conditions et la
**réinitialisation de la clé de récupération** ne font pas partie du parcours.
Une clé de récupération existante peut vérifier l’appareil ; sa réinitialisation
peut déconnecter les comptes cloud (incident upstream #21).

**Limite vérifiée de la release CLI 0.6.4 :** `auth email start` échoue avant
requête réseau, car il appelle `client.app.login.start`, absent du SDK embarqué.
Le SDK officiel expose `app.setup` : voir le commit
`8ec9b25c18466f6520b5e80e2a8fde8653a5c5b9` de `beeper/desktop-api-js`,
`src/resources/app/setup/setup.ts`. Le parcours utilisé est l’API loopback
`POST /v1/app/setup/start`, `/email`, puis `/response`. L’identifiant de requête
et le code restent dans des fichiers temporaires privés ; le token retourné
est conservé dans le champ `auth` du target `server.json`, en `0600`, comme
`saveTargetAuth` du CLI. Ne jamais appeler `/register` pour contourner une
absence de compte. La vérification utilise `/v1/app/setup/verifications`.
Préserver le journal d’une étape incertaine et examiner l’état avant reprise.

Stocker les secrets durables et les copies de récupération dans 1Password selon
le skill `one-password`. Aucun nom d’item Beeper n’est inventé ; obtenir la
référence exacte avant injection. Ne jamais transmettre une clé dans un argument
de processus. Une connexion `pending` signifie que l’identité et les droits
restent à vérifier, même si le serveur répond.

## Sauvegarde et restauration

Avant de qualifier l’intégration d’opérationnelle, sauvegarder l’état du serveur
dans un dépôt chiffré et prouver une restauration isolée. La sauvegarde Hermes
existante ne couvre pas implicitement ce nouveau répertoire.

Pour une copie cohérente, arrêter uniquement `beeper-server.service`, copier
l’intégralité de `/var/lib/hermes-integrations/beeper` en préservant modes et
propriétaires, puis reprendre le serveur. Le gateway Hermes reste actif.
Ne pas copier les bases vivantes comme de simples fichiers ; ne pas lancer une
copie restaurée avec les mêmes sessions contre Beeper cloud. Vérifier dans une
zone isolée les empreintes, les permissions et l’intégrité des bases, sans
connexion réseau. La restauration de production est une opération distincte :
préserver l’état courant et arrêter le serveur avant remplacement.

Le script `backup.py` implémente ce parcours : serveur arrêté, l’API SQLite
intègre les WAL persistants à la copie, puis le serveur reprend avant l’envoi
Restic. Le dépôt chiffré Hermes existant est réutilisé avec les tags propres
`hyacinth,beeper-server,crocus`. Aucun dépôt ou credential supplémentaire.
Les exécutables, caches, plugins et journaux sont exclus ; la restauration des
sessions exige d’abord de réinstaller les versions épinglées.

`setup-backup.py` observe les fichiers fixes à installer et refuse les contenus
inconnus. Son application exige le fichier et le SHA256 du plan ; une correction
ne peut remplacer que l’ancienne version explicitement reconnue par son SHA256.
Le setup ne déclenche pas le timer.

```sh
python3 hosts/hyacinth/services/beeper-server/setup-backup.py > /tmp/beeper-backup-plan.json
python3 hosts/hyacinth/services/beeper-server/setup-backup.py --apply --plan-file /tmp/beeper-backup-plan.json --plan-sha256 <sha256-du-plan>
ssh root@hyacinth 'systemctl start beeper-server-backup.service'
ssh root@hyacinth 'python3 /usr/local/libexec/hyacinth-beeper-backup restore-check'
```

Après preuve réelle, activer `beeper-server-backup.timer` : quotidien à 03:35,
avec 10 minutes de jitter. Le script ajoute des snapshots sans purge implicite.
La première preuve couvre 14 fichiers et deux bases SQLite avant connexion.
La preuve finale après connexion, confirmation SAS et première synchronisation
couvre **26 fichiers et deux bases SQLite** : backup chiffré et restauration
isolée réussis. Le serveur actif reste ensuite `ready`, appareil vérifié et
première synchronisation terminée. Aucun serveur restauré n’a été lancé.
Les secrets runtime restent privés et aucun export brut n’est committé.

## Vérification

Vérifier séparément : versions des exécutables, unité active, bind loopback,
`beeper targets status`, authentification et vérification de l’appareil, puis
une lecture bornée de l’API locale. Expurger tout contenu privé des comptes,
conversations et messages. Aucun envoi de message n’est un test implicite.

Références officielles :

- https://github.com/beeper/cli/blob/v0.6.4/packages/cli/docs/setup.md
- https://github.com/beeper/cli/blob/v0.6.4/packages/cli/docs/targets.md
- https://github.com/beeper/cli/issues/21
