# Bascule du runtime vers le Git distant — infra#856

Issue : <https://host.tailnet.example/jeremiealcaraz/infra/issues/856>.

**État : bascule terminée.** Le service actif utilise `/srv/jasmine-pi-dev/repo` ; le parcours HTTPS et la lecture des données ont été vérifiés dans un navigateur. Le LaunchAgent est désactivé et les deux sessions Mutagen sont pausées. Le miroir et le checkout Mac sont conservés.

## Plan figé

`plan.json` épingle la cible Jasmine CT157, le HEAD Git, les empreintes de 127
fichiers applicatifs, les drop-ins de sécurité/actions/chat/delivery existants,
le helper de sauvegarde antérieur et les fichiers exécutables de cette opération.
`source.json` permet de comparer le miroir et le checkout sans adopter des sources
différentes pendant le changement de répertoire.

Le nouveau drop-in `90-remote-git-workspace.conf` change `WorkingDirectory` vers
`/srv/jasmine-pi-dev/repo`. Le service reste `mimirelation:mimirelation`.
Le parent du workspace reçoit seulement le droit de traversée pour ce groupe
(`root:mimirelation`, mode 0710). Les sessions et le profil Pi restent root privés.
Dans le service, le checkout est monté en lecture seule et `.git`, le profil et
les sessions sont masqués. Des bind mounts fournissent deux caches Vite dédiés
sous `/var/cache/mimirelation/remote-git/`, séparés de l'aperçu root de TUIOS.

L'ExecStart existant, `process-compose.security.yml`, les fichiers d'environnement,
clés serveur, hooks actifs, migrations, répertoires de données et ports restent
ceux du profil sécurisé. Les scripts PocketBase actuels désactivent l'automigration.
Les anciens runners épinglés qui attendent le miroir refusent ce nouveau profil ;
il faut un nouveau plan revu pour un futur déploiement via ces runners.
L'installateur legacy refuse lui aussi lorsque le Git distant est canonique.

La préparation des sauvegardes PocketBase suit le `WorkingDirectory` effectif,
limité aux deux chemins connus. Les sauvegardes de données et du workspace ont
des tags et rétentions distincts, voir [`../backup/README.md`](../backup/README.md).

## Phases

```bash
just jasmine-git-workspace                       # plan et SHA256 ; aucune mutation
just jasmine-git-workspace backup-install
just jasmine-git-workspace backup-verify         # snapshot + restauration isolée
just jasmine-git-workspace backup-enable
just jasmine-git-workspace stage                # copie les fichiers épinglés
just jasmine-git-workspace probe                # namespace isolé, aucun restart app
just jasmine-git-workspace preflight
```

Le preflight exige le service actif sur le miroir, un Git propre au HEAD attendu,
la parité des sources, les drop-ins inchangés, une preuve de restauration de moins
de deux heures et le timer de sauvegarde actif. Le probe vérifie sur le LXC la
lecture seule du code, l'écriture du cache isolé et le masquage de `.git`, en
conservant le PID de l'application canonique.

Avant la bascule, obtenir un accès navigateur réel à l'origine HTTPS canonique.
L'outil navigateur doit pouvoir servir au contrôle après redémarrage ; un simple
200 obtenu par un client HTTP n'est pas une preuve de parcours dans l'application.

```bash
python3 hosts/jasmine/services/mimirelation-dev/cutover/manage.py apply \
  --expected-plan-sha256 <SHA256-affiché-par-le-dry-run>
just jasmine-git-workspace status
just jasmine-git-workspace check
```

`apply` journalise **avant** l'arrêt du service. Il installe le seul nouveau
drop-in et le helper de sauvegarde, recharge systemd, démarre le runtime et vérifie
les endpoints de santé et le graphe des modules Vite. Un journal existant interdit
le rejeu automatique. Après une coupure de transport : `status` uniquement, puis
examiner la phase ; ne pas relancer `apply`.

## HTTPS et retrait du contrôleur

Dans un vrai navigateur sur le Mac connecté au tailnet, ouvrir
`https://host.tailnet.example`, vérifier le chargement, la lecture des
données existantes et `/api/identity` avec une réponse 200 ; ne pas journaliser son
corps, les contacts, le jeton CSRF ou le cookie. Vérifier aussi le graphe Vite sur
l'origine HTTPS. Aucun test de création ou modification métier n'est requis.

Enregistrer une preuve technique bornée, issue de ce contrôle effectif :

```json
{
  "origin": "https://host.tailnet.example",
  "identityStatus": 200,
  "browserVerified": true,
  "artifact": "chemin vers le reçu du contrôle navigateur"
}
```

```bash
python3 hosts/jasmine/services/mimirelation-dev/cutover/manage.py retire-controller \
  --expected-plan-sha256 <SHA256> --browser-proof /tmp/jasmine-browser-proof.json
```

Cette phase exige la phase distante attendue et des checks réussis. Elle désactive
le LaunchAgent par `launchctl disable`, le décharge, pause la session Mutagen,
vérifie ces deux états, puis écrit `retired.json` auprès de la déclaration du
contrôleur. Les commandes partagées `start`, `ensure`, `resume`, `smoke` et l'apply
LaunchAgent refusent alors la réactivation. Le miroir et la session sont conservés.
La preuve bornée est copiée dans le journal distant avant `finish`.

Les inventaires et runbooks décrivent désormais le Git distant comme source canonique et le contrôleur comme retiré.

## Retour arrière explicite

```bash
python3 hosts/jasmine/services/mimirelation-dev/cutover/manage.py rollback \
  --expected-plan-sha256 <SHA256>
```

Le retour vérifie les empreintes, retire uniquement son drop-in, remet le helper
PocketBase et les droits du parent, puis redémarre sur le miroir préservé.
**Aucune restauration de base de données et aucune reprise Mutagen automatiques.**
Si Mutagen a déjà été retiré, sa réactivation demande une décision explicite et la
revue de `retired.json` et de la désactivation launchd. Après un rollback incomplet,
consulter le journal avant toute nouvelle mutation.
