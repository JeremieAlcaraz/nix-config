# Migration vers le contrôleur partagé `live-mirror`

## Objectif

Migrer un contrôleur historique sans recréer implicitement sa session, sans perdre de contenu beta et sans exécuter simultanément deux contrôleurs.

## Compatibilité `reuse`

Un profil de migration déclare `compatibility.strategy: reuse` et recopie exactement :

- le `session.name` historique ;
- le `session.state_directory` historique, donc le même `MUTAGEN_DATA_DIRECTORY` ;
- le label LaunchAgent historique ;
- le chemin du contrôleur historique conservé pour rollback.

Le validateur refuse toute divergence sur ces trois identités runtime. Le binaire partagé reste en version `0.18.1`, compatible avec les contrôleurs Infra actuels. Le moteur reprend la session existante avec `sync resume` ; il ne contient aucune voie `terminate`, `reset` ou recréation forcée.

## Préflight obligatoire

Pour chaque profil migré :

1. relever la session, son état, ses endpoints, ses ignores et son mode ;
2. comparer alpha/beta en lecture seule et préserver tout contenu beta-only ;
3. valider le profil et le plist en dry-run ;
4. vérifier que l’ancien contrôleur reste disponible dans Git ;
5. arrêter l’ancien LaunchAgent sans terminer la session ;
6. confirmer qu’aucun ancien processus controller ne subsiste ;
7. seulement après approbation, appliquer le nouveau contrôleur avec `LIVE_MIRROR_LEGACY_CONTROLLER_STOPPED=1` ;
8. valider status, flush, create/update/delete, exclusions, écrasement beta et reconnexion.

Le flag d’environnement ne constitue pas l’approbation : il rend explicite un prérequis déjà vérifié et approuvé. `apply.sh` refuse sinon toute bascule `reuse`.

## Rollback

Si le smoke ou la reconnexion échoue :

1. pauser le nouveau contrôleur ;
2. retirer uniquement son plist avec `launchd.sh <profile> remove` ;
3. réinstaller/recharger le plist historique ;
4. reprendre la même session et le même state directory avec l’ancien contrôleur ;
5. vérifier le miroir et documenter l’incident.

Ne jamais supprimer le state directory, terminer la session ou nettoyer la beta pendant ce rollback. Une recréation de session est une opération destructive distincte nécessitant analyse alpha/beta et nouvelle approbation.

## Canari j12zcontent / Bluebell

La migration #748 doit préserver exactement :

- session `j12z-content-bluebell` ;
- state directory `~/.local/state/content-dev-sync` ;
- label `com.j12z.content-dev-sync` ;
- destination `/srv/j12zcontent/repo` et marker existant ;
- toutes les exclusions historiques, ajoutées aux exclusions communes.

L’ancien dossier `hosts/marigold/services/content-dev-sync/` reste le rollback jusqu’aux smokes et tests de reconnexion réussis. Air, Vite, les données et le runtime Bluebell restent hors scope.
