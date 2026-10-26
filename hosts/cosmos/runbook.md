# Runbook — Cosmos

## Démarrage Proxmox

`spec.lxc.onboot: true` reste la source de vérité ; la dérive Proxmox a été corrigée.
Vérification : `just guest-onboot cosmos check`. Convergence autorisée :
`just guest-onboot cosmos apply cosmos:127` (aucun redémarrage).

## Purpose

Opérer CT127 comme host personnel canonique d’OSS Observatory. Cosmos sert la dernière réplique lorsque Marigold est hors ligne ; le checkout local et Git restent les seules sources éditables.

## Runtime contract

- parent Proxmox : `daisy` ;
- CTID : `127` ;
- environnement : `personal` ;
- workload : `oss`, runtime `process-compose` ;
- déclaration : `hosts/cosmos/services/oss/` ;
- miroir : `/opt/daisy-apps/oss/mirror`, reconstructible ;
- données : `/opt/daisy-apps/oss/data`, persistantes et sauvegardées ;
- URL : `https://host.tailnet.example`.

## Dry-runs et opérations

```bash
just host-provision cosmos
just oss-live-prepare
just oss-sync-apply
just host-apply cosmos
just host-check cosmos
```

Les commandes sans `apply` sont read-only. Provisioning, préparation runtime, création Mutagen, cutover, données, Tailscale et Notion ont des frontières d’approbation distinctes.

### Périmètre CI : runtime uniquement

Le workflow OSS utilise `./hosts/cosmos/scripts/apply.sh apply runtime` : il préserve `.env` et les credentials Restic/rclone, vérifie leur présence ainsi que le timer de backup actif/enabled, puis déploie le runtime. Il ne déchiffre pas SOPS et ne redistribue aucun secret. Si ces prérequis manquent, il refuse le déploiement avant tout transfert.

La convergence complète reste `just host-apply cosmos apply` (scope `full` par défaut), depuis un opérateur disposant de l’identité SOPS, avec approbation explicite. Un déploiement runtime ne constitue pas une certification de restauration ou une rotation de credentials.

## Reconstruction sequence

1. Confirmer que CT127 est absent ou que son remplacement destructif est explicitement approuvé.
2. Exécuter `just host-provision cosmos` et vérifier collisions, identité et template.
3. Après approbation, provisionner avec le fichier auth Tailscale requis par le provider.
4. Restaurer `/opt/daisy-apps/oss/data` selon `services/oss/backup/README.md` et valider le snapshot isolément.
5. Fournir `/opt/daisy-apps/oss/.env` hors Git via `HOST_RUNTIME_ENV_FILE`.
6. Après approbation séparée, exécuter `just oss-live-prepare apply`. Cette étape installe les versions épinglées et crée les chemins vides sans couper le service existant.
7. Après approbation Mutagen, exécuter `just oss-sync-apply apply` depuis Marigold, puis `just oss-sync-smoke`.
8. Après approbation dédiée, exécuter `just oss-pre-cutover-snapshot apply cosmos`. Cette commande arrête brièvement les anciens writers, archive `/opt/daisy-apps/oss/data` sous `/var/tmp`, vérifie SHA-256, PocketBase 0.38.1 et SQLite dans une extraction isolée, puis redémarre les anciens services sans remplacer les données actives.
9. Après approbation runtime, exécuter `just host-apply cosmos apply`.
10. Exécuter `just oss-live-check`, le smoke HMR navigateur et le smoke Aster.
11. Valider Tailscale sans mutation ; toute correction suit le golden path dans une opération approuvée.
12. Synchroniser Notion Machines dans une opération séparée.

## Rollback runtime

Le runtime immuable historique reste sous `/opt/daisy-apps/oss/app` pendant la période de validation :

```bash
systemctl disable --now oss-live.service
systemctl enable --now oss.service oss-ops.service
```

Cette commande est mutative et exige une approbation explicite. Elle ne modifie ni `/opt/daisy-apps/oss/data`, ni Mutagen, ni Tailscale. Vérifier ensuite UI, PocketBase et `/aster/status`.

## Repository-only rollback

Revert des commits applicatif et infra. Aucun service, CT, fichier de données, état Tailscale ou page Notion n’est modifié par ce rollback Git.

## Destruction

Aucune commande normale ne supprime session, miroir, cache ou donnée. Toute destruction exige approbation explicite et backup vérifié.
