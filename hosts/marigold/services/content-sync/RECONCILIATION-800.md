# Réconciliation du miroir MimiContent — #800

## État

Profil actif : `mimicontent-live-mirror.json`, appliqué et certifié le
2026-09-23. Les profils historiques restent inchangés et pausés. Ne pas utiliser
`migrate.sh` : son rollback reprendrait un alpha disparu (`~/code/j12zcontent`).

Le profil utilise `~/code/mimicontent`, la session `mimicontent-code-bluebell`, un
état isolé et le LaunchAgent `com.j12z.mimicontent-code-sync`. La destination
demeure `/srv/j12zcontent/repo` sur Bluebell.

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

## Répétition isolée validée — 2026-09-23

La sauvegarde vérifiée a été extraite localement, puis synchronisée par le vrai
Mutagen 0.18.1 avec le profil candidat et `~/code/mimicontent` comme alpha. Aucun
endpoint Bluebell n'a été utilisé par cette session d'essai.

Résultat calculé par inventaires SHA-256 complets avant/après :

- 69 665 entrées avant et 69 880 après ;
- **215 ajouts** : 62 répertoires et 153 fichiers ;
- **0 suppression** ;
- **0 contenu existant modifié** ;
- **0 mode existant modifié** ;
- **0 mutation protégée** ;
- les 153 fichiers ajoutés sont tous suivis par Git ; aucun secret, credential,
  fichier `.env`, base SQLite ou état Git n'est ajouté ;
- les ajouts sont des contrats, décisions, docs, scripts, skills et tests à la
  racine du monorepo ; aucun chemin `apps/**` n'est ajouté ou remplacé ;
- la session isolée n'a signalé aucun conflit, a été pausée, et son daemon arrêté.

Preuves conservées sous
`~/.local/state/infra-audits/issue-800/rehearsal-20260923-105936/` :
`before.json`, `after.json`, `result.json`, `ignores-applied.txt`, logs, statut
Mutagen, copie Beta résultante et état isolé. La session d'essai a l'identifiant
`sync_RXkQVQCgC8rrmKfRGR3uK4QsSwfbnGYDtd8eHuYHsUE`.

Un nouvel inventaire SHA-256 du vrai miroir Bluebell après la répétition est
strictement identique à la sauvegarde : zéro ajout, suppression, modification de
contenu ou de mode. Les quatre sessions historiques connues sont pausées, aucun
LaunchAgent Content n'est chargé, et ni la session, ni l'état, ni le plist du
candidat n'existent.

Cette preuve a autorisé le démarrage réel séparément approuvé.

## Activation réelle validée — 2026-09-23

Après une dernière vérification sans drift, la session
`sync_IKia6OQqRstXRCy9aZfGFo19tBBTO6Y8SJ1aLawzxDz` a été créée puis convergée.
L'inventaire SHA-256 complet du vrai miroir correspond exactement à la
répétition : **215 ajouts, zéro suppression, zéro contenu ou mode existant
modifié, zéro mutation protégée**.

Le workspace durable est resté propre à `1a51c42`, avec un seul worktree, aucun
brouillon actif, `KIWIFS_VERSIONING=none` et le contrat Agent Chat inchangé.
L'API, Vite et l'interface MimiContent (160 fichiers) répondent. Le LaunchAgent
canonique est chargé ; une seule session candidate est active et les quatre
sessions historiques restent pausées. Le `401` de `/api/kiwi/preferences` vu
dans le navigateur est l'état d'authentification déjà observé lors de
l'acceptance test de #152 ; il n'empêche pas le chargement de l'application.

Preuves runtime ajoutées au même dossier d'audit : `live-start.log`,
`live-after.json`, `live-postcheck-result.json`, `live-status-final.txt`,
`launchd-status.txt`, captures et extraction texte du navigateur.

## Gates appliquées au démarrage réel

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

**Contrat normal :** le miroir continu `one-way-replica` réplique les futures
suppressions de code local, comme les ajouts et modifications. Les chemins
runtime et durables listés ci-dessus restent exclus. Pour revenir avant #800,
pauser d'abord la session active puis utiliser la sauvegarde vérifiée ; ne jamais
reprendre un ancien writer pointant vers le placeholder.
