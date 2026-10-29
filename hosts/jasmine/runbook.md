# Runbook — Jasmine

## Rôle

Jasmine est le LXC personnel de MimiRelation. Le checkout Git canonique et le runtime résident sur Jasmine dans `/srv/jasmine-pi-dev/repo` depuis infra#856 ; l’ancien miroir Mutagen est conservé pour un éventuel retour arrière.

## État de livraison

Cette déclaration livre uniquement la frontière machine et les répertoires de propriété. Les capacités sont séquencées :

- host et baseline : infra #731 ;
- miroir Mutagen : infra #735 ;
- runtime : infra #732 ;
- données/backup : infra #733 ;
- publication : infra #734.

## 1. Vérifier la déclaration

Depuis `~/code/infra` :

```bash
just lxc-host-layout-check jasmine full
just inventory-validate --strict
just host-provision jasmine
just host-apply jasmine
```

Ces commandes sont sans mutation distante par défaut.

## 2. Provisionner le LXC

Seulement après commit/push et approbation explicite de la commande exacte :

```bash
LXC_TAILSCALE_AUTHKEY_FILE=/chemin/local/vers/authkey \
  just host-provision jasmine apply
```

Le provider crée CT `157` sur Daisy depuis `local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst`, avec 2 cores, 2048 Mio RAM, 512 Mio swap et 20 Gio `local-zfs`. Il crée un LXC non privilégié avec nesting, `/dev/net/tun`, DHCP sur `vmbr0`, `onboot=true` et `protection=false`.

Cette opération ne déploie pas MimiRelation, ne restaure aucune donnée, ne publie aucun service Tailscale et ne modifie pas Notion.

## 3. Préparer la frontière host

Après provisioning et approbation séparée :

```bash
just host-apply jasmine apply
```

L’apply crée uniquement :

- l’utilisateur système non-login `mimirelation` ;
- `/srv/mimirelation/repo` ;
- `/var/cache/mimirelation` ;
- `/var/lib/mimirelation/pb_data` ;
- `/var/lib/mimirelation/runtime`.

Il ne pose aucun marqueur Mutagen, n’installe aucun package applicatif et ne démarre aucun service.

## 4. Miroir Mutagen historique

Infra #735 déclare la session `mimirelation-jasmine` depuis Marigold avec `hosts/marigold/services/mimirelation-sync/live-mirror.json`. La beta `/srv/mimirelation/repo` est reconstructible et non éditable. Ne jamais y lancer Git ni modifier les sources directement.

Revue sans mutation :

```bash
just mimirelation-sync-validate
just mimirelation-sync-apply
just mimirelation-sync-test
```

Depuis infra#856, les deux sessions sont en pause et le LaunchAgent est désactivé et déchargé. `retired.json` bloque leur réactivation ; tout retour arrière exige une décision explicite et une revue du contrôleur. Le miroir et `pb_data` restent conservés.

```bash
just mimirelation-sync-status
just mimirelation-sync-check
just mimirelation-sync-launchd-check
```

## 5. Installer le runtime

Infra #732 installera les versions épinglées, l’unité systemd et le profil `process-compose.mimirelation.yml`. Vite écoutera sur `127.0.0.1:5173`, PocketBase sur `127.0.0.1:8170`, et le worker AI restera sur Marigold.

Les migrations PocketBase ne sont jamais déclenchées par une simple synchronisation Mutagen ; elles s’appliquent uniquement lors d’un démarrage/redémarrage intentionnel.

## 6. Restaurer et sauvegarder les données

Infra #733 vérifiera le snapshot produit par Relation #87, restaurera `/var/lib/mimirelation/pb_data`, puis configurera Restic. Suivre [`services/mimirelation/backup/README.md`](./services/mimirelation/backup/README.md). Ne jamais placer `pb_data` sous `/srv/mimirelation/repo`.

## 7. Publier le service privé

Après healthchecks loopback et approbation Tailscale séparée, infra #734 publie :

```text
svc:mimirelation -> root@jasmine:5173
https://host.tailnet.example
```

Aucun Funnel ou accès public n’est autorisé. La convergence passe uniquement par :

```bash
just ts-service-add mimirelation root@jasmine 5173 tag:newmachine
just mimirelation-publication-smoke
```

Vite reste sur `127.0.0.1:5173` et relaie `/api` vers PocketBase sur `127.0.0.1:8170`. Pour un rollback ciblé, désactiver uniquement le HTTPS Serve de `svc:mimirelation`, drainer ce service, retirer son entrée de `ops/tailscale/services.json`, puis resynchroniser la policy. Ne jamais utiliser `tailscale serve reset` ou `tailscale up --reset`.

## 8. Synchroniser Notion Machines

Utiliser uniquement le synchroniseur inventory-first avec le filtre Jasmine :

```bash
just inventory-notion-sync plan "" jasmine
```

Relire le plan et son hash. L’apply exige la confirmation exacte `Machines:<plan-hash>`, crée ou met à jour uniquement la page Jasmine, puis écrit son vrai `page_id` dans `inventory.yaml`. Ne jamais créer la page manuellement ni inventer l’identifiant.

## Vérifications

```bash
just host-provision jasmine check
just host-check jasmine
```

Compléter avec les checks Mutagen, runtime, restore et `just mimirelation-publication-smoke`.

## Développement distant — pilote infra#854

Le workload [`pi-dev`](services/pi-dev/README.md) ajoute un checkout Git isolé, Pi, TUIOS et Starship sur Jasmine. Accès depuis Marigold :

```bash
just jasmine-pi-dev attach
```

L’aperçu frontend du checkout distant est accessible à `http://127.0.0.1:5174` via le tunnel OpenSSH ouvert par cette commande. L’accès aux données sécurisé exige l’origine Tailscale canonique et n’est pas disponible sur cet aperçu. L’application complète utilise le même checkout Git sur son URL habituelle. Les skills de projet sont découverts normalement ; le seed initial n’en contenait aucun.

```bash
just jasmine-pi-dev
just jasmine-pi-dev check
```

## Bascule vers le Git distant — infra#856

La [bascule](services/pi-dev/cutover/README.md) est terminée : le service actif utilise `/srv/jasmine-pi-dev/repo`, le parcours HTTPS et la lecture des données ont été vérifiés dans un navigateur, et le contrôleur Mutagen est retiré. Le miroir et le checkout Mac sont conservés.

Le workspace Git, le travail non committé et les sessions/profil Pi sont désormais
[sauvegardés séparément](services/pi-dev/backup/README.md) dans Restic, avec preuve
de restauration isolée et timer toutes les 30 minutes. La sauvegarde PocketBase
conserve son périmètre et sa rétention. Le checkout Mac est conservé.

```bash
just jasmine-git-workspace            # plan figé, aucune bascule
just jasmine-git-workspace status     # état réel ; ne rejoue jamais apply
```

Avant une reprise : rétablir le contrôle navigateur, rafraîchir la preuve de
restauration si elle a plus de deux heures, relire le SHA256 du plan et relancer
le preflight. Après tout transport incertain, consulter le journal avant mutation.

## Pannes et rollback

- CT absent : rejouer le provisioning uniquement avec une nouvelle approbation et une auth key par fichier.
- Baseline partielle : `prepare-host.sh` est idempotent ; relire le dry-run puis rejouer l’apply.
- Miroir absent : réparer #735 sans toucher `pb_data`.
- Runtime absent : traiter #732 ; ne pas improviser un service.
- Données absentes : arrêter le runtime et suivre #733 ; ne pas seed automatiquement.
- Destruction : aucune commande normale n’existe ; toute suppression exige une opération dédiée approuvée.
