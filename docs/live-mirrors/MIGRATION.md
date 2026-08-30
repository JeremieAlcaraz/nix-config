# Migration vers le contrôleur partagé `live-mirror`

## Objectif

Migrer un contrôleur historique sans recréer implicitement sa session, sans perdre de contenu beta et sans exécuter simultanément deux contrôleurs.

## Compatibilité `reuse` et `replace`

Tout profil de migration recopie exactement le nom de session, le label LaunchAgent et le chemin du contrôleur historique conservé pour rollback.

`compatibility.strategy: reuse` conserve aussi le state directory historique. Cette stratégie n’est valide que si la configuration verrouillée dans la session satisfait déjà le contrat partagé.

`compatibility.strategy: replace` utilise un nouveau state directory isolé tout en conservant le même nom de session. Elle s’applique lorsque les ignores historiques ne peuvent pas satisfaire le socle commun sans recréation. L’ancienne session est pausée et laissée intacte dans son ancien state directory ; la nouvelle session est créée dans le nouveau state directory. Il n’y a donc ni `terminate`, ni `reset`, ni deux contrôleurs actifs, et le rollback reste possible en reprenant l’ancien état.

Le validateur impose ces identités et refuse qu’un profil `replace` réutilise le state directory historique. Le binaire partagé reste en version `0.18.1`, compatible avec les contrôleurs Infra actuels.

## Préflight obligatoire

Pour chaque profil migré :

1. relever la session, son état, ses endpoints, ses ignores et son mode ;
2. comparer alpha/beta en lecture seule et préserver tout contenu beta-only ;
3. valider le profil et le plist en dry-run ;
4. vérifier que l’ancien contrôleur reste disponible dans Git ;
5. arrêter l’ancien LaunchAgent, confirmer qu’aucun ancien processus controller ne subsiste, puis pauser l’ancienne session sans la terminer ;
6. confirmer que la session historique est bien pausée dans son state directory intact ;
7. pour `replace`, vérifier que le nouveau state directory est absent et que l’ancien reste intact ;
8. seulement après approbation, appliquer le nouveau contrôleur avec `LIVE_MIRROR_LEGACY_CONTROLLER_STOPPED=1` ;
9. valider status, flush, create/update/delete, exclusions, écrasement beta et reconnexion.

Le flag d’environnement ne constitue pas l’approbation : il rend explicite un prérequis déjà vérifié et approuvé. `apply.sh` refuse sinon toute bascule `reuse`.

## Rollback

Si le smoke ou la reconnexion échoue :

1. pauser la nouvelle session ;
2. retirer uniquement son plist avec `launchd.sh <profile> remove` ;
3. réinstaller/recharger le plist historique ;
4. reprendre la session intacte dans l’ancien state directory avec l’ancien contrôleur ;
5. vérifier le miroir et documenter l’incident.

Ne jamais supprimer un state directory, terminer une session ou nettoyer la beta pendant ce rollback. Le nouveau state directory reste disponible pour analyse jusqu’à une approbation de nettoyage séparée.

## Canari j12zcontent / Bluebell

La migration #748 doit préserver exactement :

- session `j12z-content-bluebell` ;
- ancien state directory intact `~/.local/state/content-dev-sync` pour rollback ;
- nouveau state directory `~/.local/state/live-mirror/content-dev-sync` pour le contrôleur partagé ;
- label `com.j12z.content-dev-sync` ;
- destination `/srv/j12zcontent/repo` et marker existant ;
- toutes les exclusions historiques, ajoutées aux exclusions communes.

La session historique ne contient pas toutes les exclusions communes et Mutagen 0.18.1 ne propose pas de commande d’édition de session. Le profil utilise donc `replace` : l’ancienne session sera pausée, jamais terminée, tandis que la nouvelle session de même nom sera créée dans le state directory partagé après inspection alpha/beta et approbation.

L’ancien dossier `hosts/marigold/services/content-dev-sync/` et son state directory restent le rollback jusqu’aux smokes et tests de reconnexion réussis. Air, Vite, les données et le runtime Bluebell restent hors scope.

### Commandes de bascule futures — ne pas exécuter sans approbation

Après inspection alpha/beta et approbation exacte :

```bash
profile=hosts/marigold/services/content-dev-sync/live-mirror.json

# Décharger d’abord l’ancien contrôleur pour éviter qu’il ne reprenne la session,
# puis pauser celle-ci sans la terminer.
./hosts/marigold/services/content-dev-sync/install-launchd.sh remove
just content-dev-sync-stop

# Créer la session de même nom dans le nouvel état isolé et charger le plist partagé.
LIVE_MIRROR_LEGACY_CONTROLLER_STOPPED=1 \
  just live-mirror-apply "$profile" apply

just live-mirror "$profile" smoke
just live-mirror "$profile" check
```

Rollback, également soumis à approbation :

```bash
profile=hosts/marigold/services/content-dev-sync/live-mirror.json
just live-mirror "$profile" stop
./ops/mutagen/live-mirror/launchd.sh "$profile" remove
./hosts/marigold/services/content-dev-sync/install-launchd.sh apply
just content-dev-sync-resume
just content-dev-sync-check
```
