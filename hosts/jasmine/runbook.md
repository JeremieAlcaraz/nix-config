# Runbook — Jasmine

## Rôle

Jasmine est le LXC personnel de MimiRelation. Le checkout Git canonique et le runtime résident sur Jasmine dans `/srv/mimirelation-dev/mimirelation` (infra#856, infra#858 puis renommage du checkout) ; l’ancien miroir Mutagen est conservé pour un éventuel retour arrière.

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

## Développement distant MimiRelation — infra#854, #856 et #858

Le workload [`mimirelation-dev`](services/mimirelation-dev/README.md) porte le Git canonique, Pi, TUIOS et le profil Fish/Starship. Depuis Marigold :

```sh
mimirelation
mimirelation check
mimirelation experiment # démo fictive #121 : http://127.0.0.1:8791
just mimirelation-workspace status
just mimirelation-workspace backup-verify
```

Le service actif utilise `/srv/mimirelation-dev/mimirelation` et sert ce checkout en direct sur https://host.tailnet.example/. La session TUIOS `mimirelation` est persistante (fenêtre Pi) ; `/srv/jasmine-pi-dev` reste un lien de compatibilité, pas une seconde copie. Il n’y a plus d’aperçu loopback 5174.

La [bascule historique #856](services/mimirelation-dev/cutover/README.md) conserve ses preuves et son plan épinglé. La [migration #858](services/mimirelation-dev/harmonize/README.md) dispose de son propre journal et de sa procédure de retour arrière. Après une erreur, consulter ce journal avant toute mutation ; ne pas rejouer apply.

Le workspace Git, les fichiers non committés et les sessions/profil Pi sont sauvegardés toutes les 30 minutes par `mimirelation-workspace-backup.timer`, tag `mimirelation-workspace`. La restauration isolée sur les nouveaux chemins est vérifiée. La sauvegarde PocketBase reste indépendante. Le miroir Git Mac est sous `~/mirrors/jeremiealcaraz/mimirelation.git`, synchronisé par fetch horaire.

Le contrôleur Mutagen reste retiré. Le checkout Mac `~/code/mimirelation` a été retiré après vérification. L’expérimentation Pi engine réside désormais sous `/srv/mimirelation-dev/mimirelation.pi-engine`, avec sa branche et son travail non committé, et fait partie de la sauvegarde du workspace. Sa [procédure](services/mimirelation-dev/experiment/README.md) décrit le service de démo et sa reconstruction.

### Tailscale

Tailscale SSH porte aussi le relais `tuios-open` (`RemoteForward` de l’alias
`jasmine-tuios`) : garder **Tailscale ≥ 1.104.4** (correctifs TS-2026-014 sur le
transfert de socket). Mise à jour par apt (dépôt officiel `stable`), lancée par
l’hyperviseur pour ne pas être coupée au redémarrage de `tailscaled`, Pi au
repos :

```sh
ssh root@daisy 'pct exec 157 -- sh -c "apt-get update && apt-get install -y --only-upgrade tailscale=<version> && tailscale version"'
```

Le redémarrage coupe quelques secondes les connexions SSH Tailscale et
https://host.tailnet.example/ ; le daemon TUIOS (détaché) et Pi
continuent, le Mac se reconnecte. Passé de 1.102.3 à 1.104.5 le 5 novembre
2026 : `RunSSH` et `serve` conservés, HTTPS 200, relais vérifié.

## Pannes et rollback

- CT absent : rejouer le provisioning uniquement avec une nouvelle approbation et une auth key par fichier.
- Baseline partielle : `prepare-host.sh` est idempotent ; relire le dry-run puis rejouer l’apply.
- Miroir absent : réparer #735 sans toucher `pb_data`.
- Runtime absent : traiter #732 ; ne pas improviser un service.
- Données absentes : arrêter le runtime et suivre #733 ; ne pas seed automatiquement.
- Destruction : aucune commande normale n’existe ; toute suppression exige une opération dédiée approuvée.
