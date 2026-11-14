# Contrôleur partagé `live-mirror`

Ce moteur Infra pilote des miroirs Mutagen `one-way-replica` depuis Marigold. Un profil JSON décrit un miroir ; le moteur mutualise les garde-fous sans mutualiser les sessions, états, clés SSH, logs ou LaunchAgents.

## Contrat d’un profil

Voir `profiles/example.json` et `profile.schema.json`. Chaque profil fixe explicitement :

- un `id` stable ;
- l’alpha locale et la beta SSH distante ;
- l’utilisateur et le groupe de la beta ;
- le marker root-owned mode `0444` ;
- le nom de session et son `state_directory` dédié ;
- le répertoire de logs et le label LaunchAgent dédiés ;
- uniquement des exclusions additionnelles ;
- une stratégie de compatibilité `new`, `reuse` ou `replace`.

`profile.py` rejette les racines dangereuses, traversées `..`, identités shell ambiguës, labels incohérents et exclusions négatives. Les profils ne peuvent donc jamais annuler `common-ignores.txt`.

## Contrat commun

- Mutagen `0.18.1` et l’archive d’agents sont épinglés par checksum dans `runtime-versions.env`.
- Le binaire est partagé sous `~/.local/libexec/live-mirror/mutagen/<version>/`, mais chaque profil exporte son propre `MUTAGEN_DATA_DIRECTORY`.
- `--no-global-configuration`, `--ignore-vcs` et `one-way-replica` sont obligatoires.
- Les wrappers OpenSSH imposent `StrictHostKeyChecking=yes`, `UpdateHostKeys=no` et un `known_hosts` propre au profil.
- `known_hosts` est produit atomiquement en mode `0600` depuis les `sshHostKeys` de la réponse Tailscale authentifiée. Aucun TOFU, `ssh-keyscan` ou contournement du contrôle n’est autorisé.
- Le moteur ne contient aucune commande normale `terminate` ou `reset` et ne commit/push jamais Git.

Les ignores Mutagen sont figés lors de la création d’une session. Toute modification d’ignores sur une session existante exige une analyse alpha/beta et une opération destructive séparément approuvée ; le moteur ne la réalise pas.

## Commandes repository-only

```bash
just live-mirror-validate ops/mutagen/live-mirror/profiles/example.json
just live-mirror-apply ops/mutagen/live-mirror/profiles/example.json
just live-mirror-launchd ops/mutagen/live-mirror/profiles/example.json
just live-mirror-test
```

Ces commandes utilisent `dry-run` par défaut. Elles valident le profil et le plist sans télécharger Mutagen, appeler SSH/Tailscale, démarrer un daemon ni modifier launchd.

## Commandes runtime

Après revue Git, commit/push et approbation exacte séparée :

```bash
just live-mirror-apply <profile> apply
just live-mirror <profile> status
just live-mirror <profile> monitor
just live-mirror <profile> flush
just live-mirror <profile> pause
just live-mirror <profile> resume
just live-mirror <profile> smoke
just live-mirror <profile> check
just live-mirror <profile> stop
```

`start` et `ensure` sont également disponibles. `stop` est un alias non destructif de `pause`.

## Sécurité du runtime

Avant une première création ou migration :

1. comparer l’alpha et la beta et préserver tout contenu beta-only utile ;
2. confirmer que les données, secrets, dépendances et caches sont hors du périmètre synchronisé ou ignorés ;
3. appliquer le marker distant avant le runtime applicatif ;
4. arrêter l’ancien LaunchAgent et vérifier qu’aucun second contrôleur ne tourne ;
5. demander une approbation exacte pour la commande `apply` ;
6. exécuter les smokes, puis tester la reconnexion ;
7. conserver l’ancien contrôleur dans Git jusqu’à validation du rollback.

`reuse` conserve le state directory historique lorsque sa configuration est déjà compatible. `replace` conserve le nom de session et le label, mais crée un state directory distinct afin de garder l’ancienne session pausée comme rollback lorsque les exclusions ont changé.

Voir `docs/guides/live-mirror-migration.md` pour le contrat de compatibilité.
