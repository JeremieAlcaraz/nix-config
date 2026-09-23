# Préparation du miroir MimiContent — #800

## État

Profil candidat : `mimicontent-live-mirror.json`. **Non activé** ; les profils
historiques restent inchangés. Ne pas utiliser `migrate.sh` pour cette bascule :
son rollback reprendrait un alpha disparu (`~/code/j12zcontent`).

Le candidat utilise `~/code/mimicontent`, une nouvelle session
`mimicontent-code-bluebell`, un nouvel état et un nouveau label LaunchAgent.
La destination demeure `/srv/j12zcontent/repo` sur Bluebell.

## Exclusions

Le socle commun reste identique pour tous les profils (secrets, VCS, bases,
dépendances et caches). Les exclusions suivantes précisent le contrat Content :

| Chemins | Traitement |
| --- | --- |
| `/content`, `/exports` | Préserver les copies Beta, aucune propagation éditoriale |
| `/.kiwi`, `**/.kiwi/state`, `**/.kiwi/server.lock` | État local/runtime non transporté |
| `/.logs`, `/.pi` | Logs et sessions locales hors miroir |
| Marqueurs Content, `.pi-cwd-placeholder` | Préserver, sans propager le placeholder |
| `/apps/kiwifs/tmp` | Binaire Air et temporaires distants préservés |
| `/apps/kiwifs/ui/dist`, `/apps/kiwifs/ui/node_modules` | Build et dépendances distants préservés |
| `/apps/kiwifs/kiwifs`, `/apps/kiwifs/ui-dist.tar.gz` | Artefacts locaux/distants non transportés |
| `/apps/kiwifs/ui/demo-static`, `/apps/kiwifs/ui/storybook-static` | Sites générés préservés |
| Les deux `/apps/kiwifs/ui/tsconfig.*.tsbuildinfo` explicitement listés | Métadonnées TypeScript préservées |
| `/apps/kiwifs/internal/storage` | **Code Go à synchroniser**, exception exacte au motif commun `storage` |

L'exception négative ne porte que sur ce répertoire précis, jamais sur `/**`.
Le validateur refuse toutes les autres négations. Les secrets et bases sous ce
répertoire restent exclus ; les autres répertoires `storage` restent ignorés.
Aucun profil existant ne reçoit implicitement cette exception.

Référence : https://mutagen.io/documentation/synchronization/ignores — les
ignores sont figés à la création ; un chemin ignoré n'est ni propagé ni supprimé.

## Preuves déjà recueillies

- HEAD local et Gitea : `c6310ed3d2a935eac269ea95f6ca28fd654e12fb`, checkout propre.
- HEAD du workspace durable Bluebell : `1a51c42db056faae227adf561553ac10133f4538`,
  ancêtre du HEAD local ; aucun diff `apps/kiwifs` entre ces deux commits.
- Comparaison SHA-256 des fichiers suivis sous `apps` : 1 247 identiques,
  zéro différent ; `.npmrc` et `ui/dist/.gitkeep` absents de Beta, intentionnellement
  exclus. Ce contrôle ne couvre pas les autres fichiers à la racine du miroir.
- Les 638 fichiers supplémentaires de l'arbre audité sont dans `demo-static`
  (608), `storybook-static` (27), le binaire `kiwifs` (1) et les deux tsbuildinfo.
- Anciennes sessions `sync_TTBtJ78VuFPAIOX5W3V8gMP9wlOW8VjGG8gUMw1O2Pv`
  et `sync_fU084jGV2ZDSrDUXKxRINRbjJVKyoFw7mOPDutSl064` pausées et conservées.
- Application active et healthcheck API réussi après la sauvegarde/restauration.

### Sauvegarde et restauration vérifiées

Archive distante :
`/var/backups/content-issue800-bzTylhWg/bluebell-before.tar`.

Contient `/srv/j12zcontent/repo` et `/var/lib/content` avec ownership numérique,
ACL et xattrs. Comparaison archive/source réussie. SHA-256 :
`e45e5795c2aca872b2a1f5a9f736eeb18486d23666c46870bb6674e907c82034`.

Copie Mac vérifiée :
`~/.local/state/infra-audits/issue-800/bluebell-bzTylhWg/` ; contient également
`comparison.json` et `beta-code-sha256.txt`.

Restauration isolée conservée :
`/var/backups/content-issue800-restore-2TjvLmMQ`.
Comparaison complète archive/restauration réussie. Ne supprimer aucun de ces
artefacts lors de la bascule. Cette sauvegarde ponctuelle ne remplace pas un
backup périodique du contenu durable.

## Tests de préparation

```bash
just live-mirror-test
python3 tests/inventory/test-content-ignore-runtime.py
```

Le second test utilise le vrai Mutagen 0.18.1 avec deux endpoints **locaux de
fixture**, sans SSH. Il vérifie la propagation du code Go et la conservation de
23 fichiers Beta exclus, dont des secrets sous le répertoire réinclus. Sa
session est pausée, son daemon isolé arrêté et ses fichiers conservés.

## Gates avant démarrage réel

1. Revalider HEAD, propreté et identité du checkout ; refuser tout placeholder.
2. Vérifier toutes les anciennes sessions et tous leurs contrôleurs : aucun
   writer actif vers la même Beta (y compris les états historiques content-dev).
3. Refaire un inventaire complet Alpha/Beta avec la politique candidate. Les
   seuls fichiers Beta-only doivent être ignorés ; bloquer tout autre chemin,
   remplacement de type ou modification inattendue. Ne pas assimiler un dry-run
   rsync à une preuve Mutagen et ne pas tronquer l'audit avec `head`.
4. Rafraîchir la sauvegarde si l'état distant a changé depuis les preuves.
5. Valider profil et rendu LaunchAgent en dry-run. Garder le démarrage automatique
   désactivé pendant la première convergence.
6. Démarrer uniquement la nouvelle session après validation des gates et de
   l'autorisation runtime ; vérifier absence de conflits, fichiers exclus
   inchangés, API/UI et code source, sans smoke destructif sur le vrai miroir.
7. Sur échec, **pauser le candidat**. Ne jamais reprendre une ancienne session
   pointant sur le placeholder. Toute restauration écrasant le miroir ou tout
   restart runtime nécessite une décision séparée.

**Limite importante :** un miroir continu `one-way-replica` propage ensuite les
suppressions du code local. Les exclusions protègent les chemins listés, pas
l'intégralité du miroir. Si « aucune suppression » doit être une propriété
permanente, ne pas activer ce mode : définir un autre contrat de déploiement.

L'issue #800 reste ouverte jusqu'à la migration et aux validations runtime.
