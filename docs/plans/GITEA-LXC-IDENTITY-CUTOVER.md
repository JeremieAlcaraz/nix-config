# Bascule d'identité Dandelion VM → LXC

> **Bascule réalisée en juillet 2026.** Ce document conserve le contrat, les résultats et les précautions de l’opération. Pour l’exploitation actuelle, consulter le [runbook Dandelion](../../hosts/dandelion/runbook.md) et le [guide de sauvegarde et restauration](../GITEA-BACKUP-RESTORE.md).

Issue : [#620 — Define the identity-preserving Dandelion LXC cutover](http://host.tailnet.example:3000/jeremiealcaraz/infra/issues/620)

Contrat machine-readable : [`hosts/dandelion/migration/cutover-contract.json`](../../hosts/dandelion/migration/cutover-contract.json)

## Exécution

La bascule a été réalisée le 2026-07-23. Les écritures ont été gelées à `2026-07-22T23:11:35Z`, puis le snapshot Restic final `136b4b0ba2d41fe46e40f517abd0d6dbb1b0423b3ce1106a3ca6d5fbcf6655a6` a été restauré sur le LXC 134. La VM 105 est arrêtée et renommée `dandelion-rollback-vm`. Le LXC canonique a été validé après reboot avec Gitea 1.26.0, PostgreSQL, l'identité Tailscale historique, `svc:gitea` et les timers Restic actifs. Un snapshot Proxmox `post-cutover-20260723` protège l'état validé.

## Décision

La production finale conserve partout le nom canonique `dandelion` :

- dossier Git et attribut NixOS : `dandelion` ;
- hostname Linux : `dandelion` ;
- nom Proxmox final : `dandelion` ;
- identité et DNS Tailscale : `host.tailnet.example` ;
- service Tailscale : `svc:gitea` ;
- page Notion Machines existante : `2c945368-aa31-804d-a0ad-cc809975a7f5`.

Le LXC de préparation utilisera l'identité temporaire `dandelion-stage`, sur Daisy avec le CTID prévu `134`. Cette identité et ce CTID ont été contrôlés libres en lecture seule le 2026-07-22. Le CT de préparation ne publiera jamais `svc:gitea`.

La VM 105 reste la production et l'unique `hosts/dandelion/inventory.yaml` actif jusqu'au cutover. Pendant la fenêtre de rollback, son nom Proxmox devient `dandelion-rollback-vm`, mais son disque reste intact et la VM reste éteinte.

## Frontières de la story #620

Cette story produit uniquement le présent plan, son contrat JSON et un test statique. Elle ne :

- crée ni ne démarre de CT ;
- n'arrête ni ne renomme la VM 105 ;
- ne déplace aucune donnée ;
- ne touche pas à Tailscale, au VIP, à Notion ou aux secrets ;
- ne change pas le kind QEMU de l'inventaire actif.

Les mutations de provisioning appartiennent à #621, la restauration parallèle à #623, la bascule réelle à #624 et le retrait de la VM à #625.

## Architecture cible préparée

| Élément | Source actuelle | Cible finale |
|---|---|---|
| Support | VM QEMU 105 sur Muscari | LXC non privilégié 134 sur Daisy |
| Nom Proxmox | `dandelion` | `dandelion` après passage par `dandelion-stage` |
| CPU | 4 vCPU | 2 vCPU |
| RAM / swap | 4 Gio / 2 Gio | 3 Gio / 1 Gio |
| Disque | 104 Gio | 64 Gio `local-zfs` |
| Gitea/PostgreSQL | services NixOS natifs | services NixOS natifs |
| Actions | externe sur Tulip | externe sur Tulip |
| Runtime OCI local | absent | interdit |
| Backup | Restic portable + archive canary | Restic portable |

## Invariant absolu d'identité

À aucun instant la VM et le LXC ne doivent annoncer simultanément :

- le hostname `dandelion` sur le réseau ;
- l'identité Tailscale canonique ;
- le DNS `host.tailnet.example` ;
- le service `svc:gitea`.

Une copie de l'état Tailscale ou des clés SSH ne doit jamais être stockée dans Git, affichée dans les logs ou transférée avant l'arrêt des services concernés. Le transfert final doit préserver l'identité de nœud Tailscale et les clés hôte SSH afin d'éviter un nouveau nœud MagicDNS ou une alerte de clé SSH.

## Prérequis bloquants

### Backup

- trois runs Restic automatiques consécutifs réussis ;
- `restic check` réussi ;
- restauration isolée filesystem réussie ;
- restauration PostgreSQL isolée réussie ;
- RPO et RTO observés documentés.

### Runner

- `daisy-large-runner` en ligne pour `ubuntu-latest` et `large-runner` ;
- aucun job en attente ;
- aucun runner ni Podman restant sur Dandelion.

Le gate runner est déjà satisfait par #626.

### Staging

- LXC `dandelion-stage` provisionné par #621 ;
- restauration récente et validations applicatives de #623 terminées ;
- email, webhooks, Actions et autres effets externes neutralisés sur le staging ;
- closure NixOS finale préconstruite sur Magnolia ;
- rollback relu à blanc avant l'ouverture de la fenêtre.

### Approbations

Chaque groupe de mutations exige une approbation explicite distincte : Proxmox, transfert d'identité Tailscale, publication du service et synchronisation Notion.

## Préchargement avant la fenêtre

#623 restaure un snapshot Restic récent sur `dandelion-stage`. Le LXC reste sous identité temporaire et ne publie aucun service. Cette copie réduit la quantité de données à traiter pendant la coupure.

Juste avant la fenêtre, exécuter uniquement des contrôles read-only :

```bash
ssh dandelion 'systemctl is-active gitea postgresql gitea-restic-backup.timer'
ssh dandelion 'sudo systemctl start gitea-restic-check.service'
ssh root@dandelion-stage 'systemctl is-active postgresql'
just host-check tulip
```

Le preflight Restic distant et l'espace libre doivent être validés **avant** le gel des écritures.

## Snapshot final obligatoire

Le snapshot final est créé après le gel des écritures et immédiatement avant la restauration finale. Il contient, sous un même snapshot ID :

- un dump PostgreSQL custom ;
- `/var/lib/gitea` ;
- le manifeste non secret ;
- une preuve de l'ID du snapshot et de l'heure du gel.

Le service quotidien actuel `gitea-restic-backup.service` ne peut pas être réutilisé tel quel pour le cutover : son trap redémarre volontairement Gitea après le backup. #624 doit fournir un mode ou une unité dédiée avec le contrat suivant :

- échec/interruption avant validation du snapshot → redémarrer Gitea sur la VM et annuler ;
- succès → conserver Gitea arrêté, écrire la preuve du snapshot et poursuivre ;
- aucune écriture ne reprend sur la VM après ce snapshot.

Tag prévu :

```text
gitea-cutover-final
```

## Séquence de bascule

### Phase 0 — Go/no-go

1. Confirmer tous les gates et approbations.
2. Confirmer que Tulip traite les jobs Actions et qu'aucun job n'est en attente.
3. Confirmer que la VM est saine et que le staging est prêt mais non exposé.
4. Enregistrer l'heure de début et les commandes exactes de rollback.

**STOP** si un gate est incomplet.

### Phase 1 — Gel des écritures

1. Annoncer la maintenance.
2. Empêcher tout lancement concurrent des timers de backup.
3. Acquérir le verrou Restic.
4. Arrêter Gitea sur la VM ; PostgreSQL reste disponible uniquement pour le dump final.
5. Vérifier qu'aucun processus Gitea n'accepte encore d'écriture.

À partir de ce point, la VM reste arrêtée jusqu'au succès final ou au rollback.

### Phase 2 — Snapshot cohérent final

1. Créer le dump PostgreSQL custom.
2. Créer le snapshot Restic tagué `gitea-cutover-final`.
3. Lire l'ID du snapshot depuis Restic, sans le deviner.
4. Vérifier `pg_restore --list`, le manifeste et la présence des chemins Gitea.
5. Stocker uniquement les preuves non secrètes de l'ID et des horaires.

**STOP et rollback simple** si une étape échoue.

### Phase 3 — Restauration incrémentale sur le staging

1. Garder Gitea et Tailscale arrêtés sur le LXC.
2. Restaurer explicitement l'ID final sur la copie préchargée.
3. Restaurer PostgreSQL dans la base finale du LXC.
4. Rétablir les propriétaires et permissions.
5. Vérifier que l'ID du manifeste restauré correspond exactement au snapshot final.
6. Comparer les comptes PostgreSQL, dépôts, objets Git, échantillons LFS, packages et attachments.

**STOP et rollback simple** tant que les écritures n'ont pas été rouvertes.

### Phase 4 — Passage de l'identité

1. Arrêter Tailscale sur la VM et confirmer que son réseau est inactif.
2. Arrêter Tailscale sur le staging.
3. Copier de façon confidentielle l'état Tailscale et les clés hôte SSH de la VM vers le LXC ; ne rien afficher.
4. Renommer dans Proxmox la VM arrêtée en `dandelion-rollback-vm`.
5. Activer sur le LXC la closure finale avec hostname `dandelion`.
6. Renommer le CT Proxmox de `dandelion-stage` vers `dandelion`.
7. Démarrer Tailscale uniquement sur le LXC.
8. Vérifier qu'une seule identité canonique est en ligne.
9. Publier le service par le flux déclaré depuis Marigold :

```bash
just ts-service-add gitea dandelion 3000
ssh dandelion 'tailscale serve status --json'
```

Aucune commande Tailscale ad hoc n'est exécutée depuis Poppy.

### Phase 5 — Validation avant réouverture des écritures

Démarrer Gitea sur le LXC, mais ne pas annoncer la fin de maintenance avant tous les contrôles read-only :

- version HTTP et API ;
- utilisateurs et comptes de tables PostgreSQL ;
- clone/fetch SSH d'un dépôt canary ;
- lecture LFS et package ;
- releases et attachments ;
- métriques, logs et alertes ;
- DNS canonique et VIP dirigés vers le LXC ;
- ancienne VM toujours arrêtée.

Si tous les contrôles passent, rouvrir les écritures et effectuer ensuite un push, un upload LFS et un workflow Actions canary.

### Phase 6 — Convergence des sources de vérité

Préparer à l'avance le patch final puis l'appliquer après validation :

- transformer **en place** `hosts/dandelion/inventory.yaml` de QEMU 105/Muscari vers LXC 134/Daisy ;
- conserver la page Notion existante et synchroniser son type, parent et VMID/CTID par le workflow suivi ;
- garder `ops/tailscale/services.json` sur `host: dandelion` ;
- consigner VM 105 et son nom de rollback dans `hosts/dandelion/runbook.md` ;
- ne pas créer un second host canonique `dandelion`.

Le dossier temporaire first-class `hosts/dandelion-stage/` créé par #621 est retiré dans le même changement repository-only qui rend l'inventaire final actif. Cette restructuration Git reste distincte des commandes Proxmox/Tailscale déjà approuvées et journalisées.

## Rollback

### Avant réouverture des écritures

Le rollback est simple car la VM contient encore l'état exact du snapshot final :

1. arrêter Gitea et Tailscale sur le LXC ;
2. retirer la publication du service du LXC par le flux déclaré ;
3. renommer le CT en `dandelion-stage` et la VM en `dandelion` ;
4. s'assurer que le LXC ne possède plus l'identité canonique active ;
5. redémarrer Tailscale puis Gitea sur la VM ;
6. republier/vérifier `svc:gitea` ;
7. valider HTTP, API et SSH ;
8. annoncer l'annulation de la bascule.

### Après réouverture des écritures

Ne jamais redémarrer directement l'ancienne VM : cela perdrait les nouvelles écritures du LXC.

1. geler les écritures sur le LXC ;
2. créer un nouveau snapshot Restic cohérent depuis le LXC ;
3. arrêter Gitea et Tailscale sur le LXC ;
4. restaurer ce snapshot sur la VM ;
5. valider PostgreSQL et les fichiers ;
6. transférer l'identité canonique vers la VM selon l'ordre inverse ;
7. vérifier qu'aucune écriture validée n'a été perdue.

## Fenêtre de rollback et retrait

La VM 105 est restée arrêtée et intacte pendant la fenêtre définie dans #625, close le 2026-07-23 sans suppression destructive (VM conservée comme archive). Le retrait effectif a eu lieu le 2026-07-26 sous #640, après re-vérification des gates (trois runs Restic automatiques réussis, `restic check` sans erreur, restore smoke filesystem + PostgreSQL réussi, clone SSH Git validé) et approbation explicite de l'utilisateur. La VM 105 et ses disques (`vm-105-disk-0`, `vm-105-disk-1`) ont été supprimés sur Muscari, ainsi que le job de réplication `105-0` et les disques répliqués orphelins sur Crocus. Il n'existe plus de VM de rollback ; toute reconstruction repose désormais uniquement sur les sauvegardes Restic.

## Estimation de la coupure

Le prototype réel a mesuré environ :

- dump PostgreSQL : 2 à 3 minutes ;
- snapshot Restic cohérent : environ 4 minutes après seed ;
- restauration complète distante : 10 à 12 minutes.

Le préchargement puis la restauration incrémentale doivent réduire le dernier poste. La fenêtre doit néanmoins réserver **30 minutes**, avec rollback déclenché si le service n'est pas validé au jalon convenu.
