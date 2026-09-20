# mimihome-sync

Miroir Mutagen infra-owned du checkout autoritatif de Marigold vers Heather :

```text
~/code/mimihome
  -> root@host.tailnet.example.:/srv/mimihome/repo
```

## Contrat

- session : `mimihome-heather` ;
- mode : `one-way-replica` ;
- profil : `live-mirror.json` ;
- moteur partagé : `ops/mutagen/live-mirror/` ;
- source de vérité : checkout Marigold + Git ;
- beta : miroir runtime reconstructible sur Heather ;
- auto-start : LaunchAgent `com.jeremiealcaraz.live-mirror.mimihome-sync` ;
- état et logs isolés sous `~/.local/{state,log}/live-mirror/mimihome-sync` ;
- compatibilité `new` : aucun ancien contrôleur, état ou LaunchAgent à migrer.

Les wrappers OpenSSH imposent `StrictHostKeyChecking=yes`. Le `known_hosts` dédié est produit depuis les clés SSH authentifiées par Tailscale. Aucun TOFU, scan brut, accès public, commit ou push Git n’est permis.

## Déplacement du checkout alpha

Une session Mutagen active reste attachée au chemin alpha utilisé lors de sa création. Avant tout nouveau déplacement du checkout canonique, mettre la session en pause, modifier et valider ce profil, puis faire approuver son remplacement contrôlé. Ne jamais laisser l’ancien chemin sous forme de dossier vide : en `one-way-replica`, ses suppressions seraient propagées vers la beta reconstructible.

## Frontières

Le miroir transporte le code, notamment `pb_migrations`, mais n’exécute rien. VCS, `.env*`, secrets, credentials, `node_modules`, caches, logs, builds, binaire PocketBase, archives de snapshot, SQLite, `pb_data`, uploads et données runtime sont exclus.

Les données durables restent sous `/var/lib/mimihome`; dépendances et caches distants restent sous `/var/cache/mimihome`. Ces chemins sont hors racine miroir et survivent aux synchronisations.

## Commandes repository-only

```bash
just mimihome-live-prepare
just mimihome-sync-validate
just mimihome-sync-apply
just live-mirror-launchd hosts/marigold/services/mimihome-sync/live-mirror.json
just mimihome-sync-test
```

Ces commandes sont dry-run par défaut et ne contactent pas Heather, ne téléchargent pas Mutagen et ne modifient pas launchd.

## Activation séparément approuvée

Après revue, commit et push :

```bash
just mimihome-live-prepare apply
just mimihome-sync-apply apply
just mimihome-sync-smoke
just mimihome-sync-check
```

Les opérations `reset` et `terminate` sont absentes. `stop` ne fait que pauser la session. Runtime Mimihome, données, backup, Tailscale Serve et Notion restent respectivement dans #781, #782 et #783.

## Validation live #780

Le bootstrap Heather, la session `mimihome-heather` et le LaunchAgent ont été activés après commit/push et approbation dédiée. Les smokes ont validé create/update/delete, exclusions obligatoires et écrasement beta sans altérer l’alpha. Le scénario de résilience a confirmé la pause sans propagation, le rattrapage après reprise, le nettoyage distant, la reconnexion SSH et la récupération après redémarrage du LaunchAgent.

Le checkout source est resté propre et la session finale est connectée en `one-way-replica`, en attente de changements. Aucun runtime, donnée durable, backup, Serve ou objet Notion n’a été créé.
