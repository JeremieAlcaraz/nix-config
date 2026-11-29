# Développement distant MimiRelation sur Jasmine

Le workspace canonique est `/srv/mimirelation-dev/mimirelation` ; une variante vit à côté sous `/srv/mimirelation-dev/mimirelation.<variante>` ([convention](../../../../ops/dev-shell/README.md#convention-des-checkouts), [renommage](layout/README.md)). Le service MimiRelation et Pi travaillent sur ce même checkout Git. Depuis le Mac :

```sh
mimirelation
# équivalent depuis infra :
just mimirelation
```

La commande rejoint la session TUIOS **mimirelation** (fenêtre Pi) et maintient le relais SSH optionnel du Mac. Git utilise désormais une clé propre à Jasmine, limitée au dépôt MimiRelation ([accès autonome #879](gitea-access.md)). L’application tourne sur https://host.tailnet.example/ : le service y sert ce checkout en direct (rechargement à chaud) avec l’identité Tailscale requise pour les données. L’ancien aperçu loopback 5174 a été retiré car il faisait doublon sans accès aux données.

Quitter TUIOS : `prefix + d` détache et laisse tourner Pi. « Kill and quit » (`prefix + q`) détruit la session ; la commande suivante la recrée alors automatiquement (shell + Pi `--continue`, qui reprend la dernière conversation).

Popups TUIOS (dépôt `tuios-tools`, installées et épinglées par `just tuios-tools install jasmine`, voir `ops/tuios-tools/`) : `prefix + l` liste les worktrees et bascule de session, `prefix + y` liste les liens du panneau et ⏎ les ouvre dans le navigateur du Mac. Ce relais passe par l’alias SSH `jasmine-tuios` (`ssh-config`), qui est l’`addr` de `[hosts.jasmine]` côté Mac ; voir `hosts/marigold/services/tuios-open/`.

## Chemins et commandes

| Usage | Chemin |
|---|---|
| Git et code applicatif | `/srv/mimirelation-dev/mimirelation` |
| Conversations Pi | `/srv/mimirelation-dev/sessions` |
| Profil Pi minimal | `/srv/mimirelation-dev/profile` |
| Outils Pi épinglés et déclarations | `/opt/infra/mimirelation-dev` |
| État des sauvegardes workspace | `/var/lib/mimirelation-workspace-backup` |
| Journal de migration #858 | `/var/lib/mimirelation-workspace-migration-858` |

```sh
mimirelation check
mimirelation start             # conserve la session existante
mimirelation smoke             # appel Clover, sans session enregistrée
just dev-shell jasmine check
just mimirelation-workspace status
just mimirelation-workspace backup-verify
```

Le profil commun Fish/Starship/eza est déclaré par `dev-shell.json` et géré dans [`ops/dev-shell`](../../../../ops/dev-shell/README.md). `c` rejoint le checkout, `pi` ouvre le profil distant et `ll` reprend les options du Mac. Les terminaux déjà ouverts conservent leurs processus ; un nouveau shell charge le profil actualisé.

TUIOS conserve les processus pendant une déconnexion SSH. Les sessions Pi sont aussi sauvegardées sur disque ; un redémarrage du conteneur ne conserve pas les processus actifs. La clé Git dédiée à Jasmine permet les opérations authentifiées sans Mac ; lecture, écriture temporaire et refus hors dépôt ont été vérifiés sans agent SSH. L’accès API utilise le compte Bot non-admin et l’unique jeton commun `gitea-workspace`, installé depuis `Personal/gitea-workspace` et vérifié depuis Jasmine le 2026-11-08 ; voir [gitea-access.md](gitea-access.md). Les prochains hosts réutiliseront le même item après intégration déclarative. Aucun jeton administrateur central ni jeton API par host. Un push métier reste une action distincte autorisée par le propriétaire.

Pi **1.4.0**, Node **22.23.3**, TUIOS (pin unique [`ops/tuios/release.json`](../../../../ops/tuios/release.json), **0.13.3**), Starship **1.27.0** et eza **0.23.5** restent épinglés. Clover `gpt-6-luna` est le seul modèle déclaré. Extensions, MCP, templates et thèmes sont désactivés ; la clé existante est résolue dans le processus Pi, sans export. Deux skills portables sont déclarés par empreinte dans `skills.json` ; les skills du projet sont découverts normalement après confiance Pi lorsque requise. Le harness complet du Mac n’est pas synchronisé.

## Protection et historique

Le timer `mimirelation-workspace-backup.timer` sauvegarde Git, fichiers non committés, conversations et profil toutes les 30 minutes. Il exclut dépendances, builds, données PocketBase et credentials. Les credentials Gitea ont une récupération séparée : sauvegarde historique de la clé Git sous SOPS, puis source durable 1Password pour le nouveau provisioning, avec sa procédure et l’état des preuves dans [gitea-access.md](gitea-access.md). Voir [`harmonize/README.md`](harmonize/README.md) pour restauration et reprise.

La sauvegarde PocketBase demeure séparée sous `../mimirelation/backup/`. Le miroir Git Mac se trouve sous `~/mirrors/jeremiealcaraz/mimirelation.git`, sans checkout ni dépendances ; le [job générique](../../../marigold/services/git-mirrors/README.md) lance un fetch horaire.

- **#854** : installation du pilote, preuves dans [`VERIFIED.md`](VERIFIED.md).
- **#856** : bascule du runtime vers le Git distant ; plan et reçus historiques dans [`cutover/`](cutover/README.md).
- **#858** : harmonisation et miroir Mac ; [`harmonize/`](harmonize/README.md).

Le bootstrap #854 est désormais refusé pour éviter une réinstallation implicite sur un runtime actif. Les fichiers `backup/` et le plan #856 sont conservés comme sources historiques épinglées ; la configuration active de sauvegarde se trouve dans `harmonize/config.json`. Les anciens chemins `/srv/jasmine-pi-dev` et `/opt/infra/jasmine-pi-dev` sont des liens de compatibilité nécessaires aux processus déjà ouverts. Ils ne désignent pas d’autres copies du code.

Le checkout Mac `~/code/mimirelation` a été retiré après vérification. L’expérimentation #121 est sous `/srv/mimirelation-dev/mimirelation.pi-engine`, désormais worktree lié au dépôt principal, avec sa branche `pi-engine-test`, ses changements non committés et ses checkpoints Pi. HEAD, références, diff et fichiers non suivis ont été comparés avec la copie Mac. La variante et la sauvegarde sont déployées ; les 56 tests chat passent sur Linux et les deux moteurs répondent dans le navigateur. `mimirelation experiment` ouvre le tunnel vers la démo sur http://127.0.0.1:8791. Voir la [procédure de l’expérimentation](experiment/README.md) pour le service, la restauration et les preuves du déplacement. Les autres projets feront l’objet d’opérations séparées.
