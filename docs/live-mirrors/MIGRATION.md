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

La migration #748 a préservé exactement :

- session `j12z-content-bluebell` ;
- ancien state directory intact `~/.local/state/content-dev-sync` pour rollback ;
- nouveau state directory `~/.local/state/live-mirror/content-dev-sync` pour le contrôleur partagé ;
- label `com.j12z.content-dev-sync` ;
- destination `/srv/j12zcontent/repo` et marker existant ;
- toutes les exclusions historiques, ajoutées aux exclusions communes.

La session historique ne contenait pas toutes les exclusions communes et Mutagen 0.18.1 ne propose pas de commande d’édition. Le profil a donc utilisé `replace`. Le préflight a aussi découvert deux sessions historiques de même nom ; elles ont toutes deux été pausées et conservées sans `terminate` ni `reset`. Une seule session partagée est active dans le nouvel état.

La comparaison rsync dry-run avant et après bascule n’a trouvé aucune différence actionnable ni suppression beta-only. Create/update/delete, exclusions, écrasement beta, pause/reprise/flush, reconnexion LaunchAgent et marker `root:contentdev:444` ont réussi. Air, Vite, les données et le runtime Bluebell n’ont pas été modifiés.

Le contrôleur dupliqué a été retiré après ces validations. Son implémentation reste récupérable dans Git au commit `a9934935` et l’ancien state directory reste intact.

### Archivage déclaratif #831

La déclaration courante du profil historique est imbriquée sous
`hosts/marigold/services/content-sync/legacy/content-dev-sync/` et l’ancien
runtime Bluebell sous `hosts/bluebell/services/content/rollback/content-dev/`.
Ces chemins sont des archives de récupération, pas des workloads actifs. Les
commandes `git archive a9934935` ci-dessous conservent volontairement les anciens
chemins tels qu’ils existaient dans ce commit.

### Évolution code-only #761

#761 ajoute `/content` aux ignores verrouillés. Comme la session existante ne peut pas être éditée, `hosts/marigold/services/content-sync/migrate.sh` pause et préserve `j12z-content-bluebell`, puis crée `j12z-content-code-bluebell` dans `~/.local/state/live-mirror/content-code-sync`. Le profil historique exact reste suivi dans `legacy-live-mirror.json`; le rollback déclaré ne termine ni ne reset aucune session. `/content` ignoré reste présent sur Beta mais n’est plus scanné, propagé ou supprimé.

### Rollback d’urgence — approbation séparée obligatoire

Restaurer le contrôleur historique dans un chemin durable, puis basculer vers son état pausé :

```bash
profile=hosts/marigold/services/content-dev-sync/live-mirror.json
rollback_root="$HOME/.local/libexec/content-dev-sync-rollback/source"
mkdir -p "$rollback_root"
git archive a9934935 hosts/marigold/services/content-dev-sync \
  | tar -x -C "$rollback_root"
legacy="$rollback_root/hosts/marigold/services/content-dev-sync"

just live-mirror "$profile" stop
./ops/mutagen/live-mirror/launchd.sh "$profile" remove
"$legacy/install-launchd.sh" apply
"$legacy/content-dev-sync.sh" resume
"$legacy/content-dev-sync.sh" check
```

Ne pas supprimer ensuite les anciens ou nouveaux états sans une approbation de nettoyage distincte.

## Mimibook / Buttercup

La migration #749 a utilisé la même stratégie réversible `replace` :

- session `mimibook-buttercup` et label `com.jeremiealcaraz.mimibook-sync` préservés ;
- ancien état `~/.local/state/mimibook-sync` pausé et intact ;
- nouvel état `~/.local/state/live-mirror/mimibook-sync` actif ;
- destination `/srv/mimibook/repo`, owner `mimibook` et marker préservés ;
- contrôleur historique récupérable au commit `3d6dcf7d`.

La bascule a validé create/update/delete, exclusions obligatoires, écrasement beta, pause/reprise, récupération de la session existante et reconnexion du LaunchAgent. Aucun runtime Mimibook, Serve, backup ou état `/var/lib/mimibook` n’a été modifié.

Le rollback suit la procédure générique ci-dessus en restaurant `hosts/marigold/services/mimibook-sync` depuis `3d6dcf7d`, puis en reprenant l’état historique. Il exige une approbation séparée.
