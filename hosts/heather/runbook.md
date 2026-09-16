# Runbook — Heather

## Objet

Reconstruire et vérifier le LXC Heather sans mélanger création de machine, miroir de code, runtime, données, publication et inventaire Notion.

## Ordre de reconstruction

1. **Provision** — créer le CT 158 depuis l’inventaire avec `pve-ct-provider`.
2. **Mirror** — préparer les frontières vides, puis activer le profil Mutagen `mimihome-sync` de #780.
3. **Apply** — installer et activer le runtime applicatif uniquement via #781.
4. **Restore** — restaurer les données PocketBase uniquement via #782.
5. **Check** — vérifier l’identité machine, le miroir, le runtime et le backup certifié.

Le miroir Mutagen de l’issue #780 doit exister avant l’activation du runtime #781. La publication privée et la fiche Notion restent dans #783.

## Préflight repository-only

```bash
just host-provision heather
just host-apply heather
just lxc-host-layout-check heather full
just inventory-guardrails
```

Ces commandes ne doivent contacter ni Proxmox, ni Tailscale, ni Notion lorsqu’elles sont utilisées en dry-run.

Le profil miroir possède ses propres dry-runs :

```bash
just mimihome-live-prepare
just mimihome-sync-validate
just mimihome-sync-apply
just live-mirror-launchd hosts/marigold/services/mimihome-sync/live-mirror.json
just mimihome-sync-test
```

## Provisioning

La déclaration Git doit être committée et poussée avant de demander l’approbation runtime. Après approbation explicite uniquement :

```bash
LXC_TAILSCALE_AUTHKEY_FILE=/chemin/local/root-only \
just host-provision heather apply
```

L’auth key n’est jamais passée en valeur, affichée ou committée. Sa copie durable et récupérable reste dans 1Password ; le fichier local n’est qu’un transport runtime avec permissions strictes.

Puis vérifier en lecture seule :

```bash
just host-check heather
```

## États attendus après #779

- CT Heather présent et démarré seulement après approbation ;
- identité Tailscale machine disponible pour SSH ;
- aucun miroir Mutagen ;
- aucun service Mimihome ;
- aucune donnée PocketBase transférée ;
- aucun `tailscale serve` ou VIP `svc:mimihome` ;
- aucune page Notion créée.

## Validation live #779

Heather a été provisionné depuis l’archive Debian 12 épinglée après commit/push et approbation dédiée. `just host-check heather` et les contrôles indépendants ont validé CTID, placement, ressources, rootfs, LXC non privilégié, nesting, TUN, lifecycle, hostname, OS et identité Tailscale. L’auth key one-shot a été supprimée puis révoquée.

La frontière était volontairement vide : aucun miroir, répertoire Mimihome, listener applicatif, service systemd, donnée, Tailscale Serve ou page Notion n’avait été créé.

## Validation live #780

Le miroir `~/Downloads/mimihome` → `/srv/mimihome/repo` est actif sous la session dédiée `mimihome-heather`. Le marqueur immuable, les exclusions sensibles, l’autorité alpha, create/update/delete, pause/reprise, rattrapage, reconnexion et récupération du LaunchAgent ont été certifiés. Le checkout source est resté propre.

La beta demeure reconstructible : runtime, données persistantes, backup, Tailscale Serve et Notion restent absents et relèvent de #781 à #783.

## Runtime #781

Les dry-runs sont sans contact distant :

```bash
just mimihome-clover-credential
just mimihome-runtime-apply
just mimihome-runtime-test
```

Après commit/push, demander l’approbation exacte `MIMIHOME-CLOVER-HEATHER`. Le contrôleur extrait alors uniquement la clé `cpa_*` existante de Clover CT 115 via Crocus, la valide contre `/models`, la matérialise dans un répertoire temporaire `0600`, la transporte vers Heather, puis supprime systématiquement la copie locale. La valeur n’est jamais affichée.

L’apply installe les outils épinglés, les dépendances hors miroir, l’état agent non secret, puis `mimihome.service`. PocketBase utilise un répertoire de migrations de service volontairement vide ; les migrations explicites restent séparées.

Contrôles read-only et smoke borné :

```bash
just mimihome-runtime-check
just mimihome-runtime-smoke
```

## Données, backup et restauration #782

Dry-runs sans SSH ni credential :

```bash
just mimihome-data-import
just mimihome-backup-setup
just mimihome-restore-smoke
just mimihome-backup-test
```

Les mutations restent séquencées par quatre confirmations distinctes : import atomique du snapshot local, convergence des credentials/unités, premier backup vérifié, puis restore isolé. Le timer exige une cinquième confirmation et ne peut être activé que si le restore certifie le même snapshot que `last-success.json`.

La certification live du 15 septembre 2026 a validé l’import atomique, le premier snapshot chiffré, le contrôle intégral Restic, le restore isolé et l’activation contrôlée du timer. `backup.required` et `backup.configured` sont maintenant vrais. Voir [`services/mimihome/backup/README.md`](./services/mimihome/backup/README.md).

## Publication privée et Notion #783

Plan Tailscale sans mutation :

```bash
just mimihome-publication-apply
```

Après commit/push et approbation exacte `MIMIHOME-TAILSCALE-HEATHER`, l’apply synchronise uniquement la policy de `svc:mimihome`, assure le service HTTPS 443 et configure Heather vers `http://127.0.0.1:5173`. Cette publication a été certifiée le 15 septembre 2026, y compris son délai d’auto-approbation, HTTPS, API same-origin et HMR WSS. Contrôler ensuite :

```bash
just mimihome-publication-check
just host-check heather
```

Le rollback réseau doit être ciblé : `scripts/tailscale/ts-service-drain-on-host.sh root@heather mimihome dry-run tailscale-ssh`, puis, après approbation dédiée, le même appel en `apply`. Retirer ensuite seulement l’entrée `mimihome` de `ops/tailscale/services.json` et resynchroniser sa policy. Ne jamais utiliser `tailscale serve reset` ou `tailscale up --reset`.

Notion reste une seconde mutation distincte :

```bash
just inventory-notion-sync plan "" heather
```

Relire le plan et son hash. L’apply exige `Machines:<plan-hash>`, ne crée ou ne met à jour que Heather, puis écrit le vrai `page_id` dans l’inventaire. Aucun identifiant ne doit être inventé. La création bornée a été certifiée le 16 septembre 2026 ; `python3 scripts/inventory/reconcile-notion-machines.py check --host heather` ne rapporte aucun drift Heather. Les orphelins globaux restent strictement report-only.

## Destruction

Aucune commande de destruction n’est exposée. Toute suppression de Heather exige une opération dédiée et une approbation explicite.
