# mimijob-sync

Miroir Mutagen infra-owned du checkout autoritatif de Marigold vers Jonquil :

```text
~/code/mimijob
  -> root@host.tailnet.example.:/srv/mimijob/repo
```

## Contrat

- session : `mimijob-jonquil` ;
- mode : `one-way-replica` ;
- profil : `live-mirror.json` ;
- moteur partagé : `ops/mutagen/live-mirror/` ;
- source de vérité : checkout Marigold + Git ;
- beta : miroir runtime reconstructible sur Jonquil ;
- auto-start : LaunchAgent `com.jeremiealcaraz.live-mirror.mimijob-sync` ;
- état et logs isolés sous `~/.local/{state,log}/live-mirror/mimijob-sync` ;
- compatibilité `new` : aucun ancien contrôleur, état ou LaunchAgent à migrer.

Les wrappers OpenSSH imposent `StrictHostKeyChecking=yes`. Le `known_hosts` dédié est produit depuis les clés SSH authentifiées par Tailscale. Aucun TOFU, scan brut, accès public, commit ou push Git n’est permis.

## Déplacement du checkout alpha

Une session Mutagen active reste attachée au chemin alpha utilisé lors de sa création. Avant tout nouveau déplacement du checkout canonique, mettre la session en pause, modifier et valider ce profil, puis faire approuver son remplacement contrôlé. Ne jamais laisser l’ancien chemin sous forme de dossier vide : en `one-way-replica`, ses suppressions seraient propagées vers la beta reconstructible.

## Frontières

Le miroir transporte le code, notamment `pb_migrations`, mais n’exécute rien. VCS, `.env*`, secrets, credentials, état Pi, `node_modules`, caches, logs, builds, binaire PocketBase, archives de snapshot, SQLite, `pb_data`, uploads et données runtime sont exclus.

Les données durables restent sous `/var/lib/mimijob`; dépendances et caches distants restent sous `/var/cache/mimijob`. Ces chemins sont hors racine miroir et survivent aux synchronisations.

## Commandes repository-only

```bash
just mimijob-live-prepare
just mimijob-sync-validate
just mimijob-sync-apply
just live-mirror-launchd hosts/marigold/services/mimijob-sync/live-mirror.json
just mimijob-sync-test
```

Ces commandes sont dry-run par défaut et ne contactent pas Jonquil, ne téléchargent pas Mutagen et ne modifient pas launchd.

## Activation séparément approuvée

Après revue, commit et push :

```bash
just mimijob-live-prepare apply
just mimijob-sync-apply apply
just mimijob-sync-smoke
just mimijob-sync-check
```

Les opérations `reset` et `terminate` sont absentes. `stop` ne fait que pauser la session. Runtime Mimijob, données, backup, Tailscale Serve et Notion restent dans les issues #788 à #792.

## Validation live #787

Le bootstrap Jonquil, la session `mimijob-jonquil` et le LaunchAgent ont été activés le 17 septembre 2026 après commit/push et approbation dédiée. Les smokes ont validé create/update/delete, exclusions communes et spécifiques à Mimijob, écrasement beta sans altérer l’alpha, pause sans propagation et rattrapage après reprise.

La récupération a été certifiée en arrêtant uniquement le daemon Mutagen isolé de `mimijob-sync`, puis en relançant le controller via launchd : les deux endpoints se sont reconnectés et la session est revenue à `Watching for changes`. Le checkout source est resté propre et toutes les fixtures ont été supprimées.

La beta ne contient ni VCS, données PocketBase, état Pi, credentials, dépendances, caches, builds, snapshots ou binaire PocketBase. Aucun runtime, backup, Serve ou objet Notion n’a été créé.
