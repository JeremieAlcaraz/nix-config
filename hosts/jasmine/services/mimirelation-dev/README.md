# Développement distant MimiRelation sur Jasmine

Le workspace canonique est `/srv/mimirelation-dev/mimirelation` ; une variante vit à côté sous `/srv/mimirelation-dev/mimirelation.<variante>` ([convention](../../../../ops/dev-shell/README.md#convention-des-checkouts), [renommage](layout/README.md)). Le service MimiRelation et Pi travaillent sur ce même checkout Git. Depuis le Mac :

```sh
mimirelation
# équivalent depuis infra :
just mimirelation
```

La commande rejoint la session TUIOS **mimirelation** (fenêtre Pi) et maintient le transfert de l’agent SSH pour Git. L’application tourne sur https://host.tailnet.example/ : le service y sert ce checkout en direct (rechargement à chaud) avec l’identité Tailscale requise pour les données. L’ancien aperçu loopback 5174 a été retiré car il faisait doublon sans accès aux données.

Quitter TUIOS : `prefix + d` détache et laisse tourner Pi. « Kill and quit » (`prefix + q`) détruit la session ; la commande suivante la recrée alors automatiquement (shell + Pi `--continue`, qui reprend la dernière conversation).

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

TUIOS conserve les processus pendant une déconnexion SSH. Les sessions Pi sont aussi sauvegardées sur disque ; un redémarrage du conteneur ne conserve pas les processus actifs. Les clés privées Git restent sur le Mac : les opérations Git authentifiées nécessitent le tunnel et l’agent du Mac. Un push reste une action distincte autorisée par le propriétaire.

Pi **1.4.0**, Node **22.23.3**, TUIOS **0.11.1**, Starship **1.27.0** et eza **0.23.5** restent épinglés. Clover `gpt-6-luna` est le seul modèle déclaré. Extensions, MCP, templates et thèmes sont désactivés ; la clé existante est résolue dans le processus Pi, sans export. Deux skills portables sont déclarés par empreinte dans `skills.json` ; les skills du projet sont découverts normalement après confiance Pi lorsque requise. Le harness complet du Mac n’est pas synchronisé.

## Protection et historique

Le timer `mimirelation-workspace-backup.timer` sauvegarde Git, fichiers non committés, conversations et profil toutes les 30 minutes. Il exclut dépendances, builds, données PocketBase et credentials. Voir [`harmonize/README.md`](harmonize/README.md) pour restauration et reprise.

La sauvegarde PocketBase demeure séparée sous `../mimirelation/backup/`. Le miroir Git Mac se trouve sous `~/c-mirrors/jeremiealcaraz/mimirelation.git`, sans checkout ni dépendances ; son [gestionnaire](../../../marigold/services/mimirelation-git-mirror/README.md) crée des snapshots historiques avant toute synchronisation et après vérification.

- **#854** : installation du pilote, preuves dans [`VERIFIED.md`](VERIFIED.md).
- **#856** : bascule du runtime vers le Git distant ; plan et reçus historiques dans [`cutover/`](cutover/README.md).
- **#858** : harmonisation et miroir Mac ; [`harmonize/`](harmonize/README.md).

Le bootstrap #854 est désormais refusé pour éviter une réinstallation implicite sur un runtime actif. Les fichiers `backup/` et le plan #856 sont conservés comme sources historiques épinglées ; la configuration active de sauvegarde se trouve dans `harmonize/config.json`. Les anciens chemins `/srv/jasmine-pi-dev` et `/opt/infra/jasmine-pi-dev` sont des liens de compatibilité nécessaires aux processus déjà ouverts. Ils ne désignent pas d’autres copies du code.

L’ancien miroir Mutagen `/srv/mimirelation/repo` et le checkout Mac `~/code/mimirelation` restent conservés ; leur retrait exige un examen des données utiles. Le travail expérimental `mimirelation-pi-engine` reste indépendant. Les autres projets feront l’objet d’opérations séparées.
