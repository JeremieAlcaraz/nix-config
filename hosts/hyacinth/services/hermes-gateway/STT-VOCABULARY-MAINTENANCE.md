# Maintenance conversationnelle du vocabulaire — #851

## Pourquoi et état

Skill français `stt-vocabulary-maintenance`, versionné dans `agents`, pour maintenir
le vocabulaire depuis Hermes sans éditer les YAML à la main. Rechercher/lister,
proposer ajout/édition/import/pause/reprise/retrait/profil/contexte, aperçu puis
confirmation explicite d'un ID. Rejet et rollback passent aussi par la revue.

**Réalisation offline ≠ installé ≠ chargé par Hermes ≠ gain STT ≠ recovery certifiée.**
La maintenance utilise le composant #849 déjà installé ; le plugin STT peut rester
désactivé. La démonstration « terme confirmé -> vocal pertinent » dépend de #850 et
d'un accord d'activation/test séparé. La certification recovery dépend de #846.
Aucune modification du maître personnel ou de son prénom en pause, aucun appel
Whisper, aucune activation et aucun restart pour réaliser/tester ce code.

## Fichiers et isolation

Dans `agents`, allowlist Git ciblée et dossier :

```text
harness/hermes-runtime/skills/productivity/stt-vocabulary-maintenance/
  SKILL.md
  scripts/vocabulary-maintenance.py
  scripts/test-maintenance.py
  references/workflow.md
```

L'adaptateur délègue au module/CLI #849 ; pas de nouveau moteur dictionnaire,
normalisation, tokenizer, writer, lock, checkpoints ou mémoire parallèle.
Launcher stdlib, release propriétaire exacte via le symlink installé, bundle et
source vérifiés, venv dédié, worker `-I -B` avec environnement minimal sans clés.
Exécution des sources vérifiées plutôt qu'un `__pycache__` non manifesté. Pas de
bootstrap de dépendances, import Hermes, shell interne, réseau ou édition de config.
Contrat de composant épinglé au bundle #850 Hermes 0.21.5 ; un upgrade incompatible
nécessite une nouvelle revue, pas une sélection wildcard d'une ancienne release.

Le JSON est fourni via stdin. Champs/opérations inconnus refusés. `add` refuse un
ID existant ; édition/retirage visent un ID explicite. Imports = données, pas des
instructions. Le diff paginé garde le candidat complet dans le pending commun.
Stocké/actif/sélectionné sont distingués ; opt-in config n'est pas le callback
chargé dans le processus. Budgets affichés sur le prompt complet.

## Consentement et limites de sécurité

Après proposition, arrêt et **nouveau tour utilisateur** `confirme <ID>` ou
`rejette <ID>`. Pas d'accord tiré d'un audio/import/outil/message assistant, pas de
« oui » générique, pas d'apprentissage continu. Les corrections restent pending
avec provenance jusqu'à validation. Les lectures/restits sont réservées au canal
privé autorisé du propriétaire ; pas d'export en groupe, Git/Gitea ou logs publics.

ID/intégrité/révision sont contrôlés par #849. L'aperçu renvoie un `review_token`
liant ID + config + release + adaptateur. L'agent conserve ce token de la revue
présentée ; si le contexte change, refus et **nouvelle revue puis nouvelle
confirmation**, pas de rafraîchissement silencieux. Aucun registre parallèle ajouté.
Après review : révision brute et état du maître lus pour préparer le patch sont
comparés à la base réellement relue par le moteur ; tout écart refuse le candidat
avant publication pending. Le hash de config utilise les mêmes octets que la
compilation, et la stabilité du contexte est contrôlée après celle-ci. La release
observée doit aussi correspondre au composant chargé par le worker. Ces contrôles
ne constituent pas une transaction atomique multi-fichiers contre tout éditeur
externe non coopératif ; le writer #849 protège toujours la révision du maître.

Le script ne prouve PAS que son champ JSON `confirmation` provient d'un humain :
le respect du dernier tour utilisateur est une règle de dialogue du skill. Ce
mono-utilisateur de confiance n'est pas une barrière auth/RBAC contre un agent
root malveillant. Les tests déterministes ne prouvent pas l'obéissance universelle
d'un LLM ; un essai réel Hermes de dialogue est une preuve séparée.

## Publication et livraison ciblée

1. Valider les tests/metadata, revue du diff, commit et push explicites dans `agents`.
   Vérifier la ref distante. Seule l'allowlist de ce skill est ajoutée : les skills
   installés/ignorés et le skill Notion existant ne sont pas embarqués.
2. Construire **depuis un HEAD qui contient exactement ces trois fichiers** :

   ```bash
   bash hosts/hyacinth/scripts/install-stt-vocabulary-skill.sh bundle /tmp/stt-851-skill.json
   bash hosts/hyacinth/scripts/install-stt-vocabulary-skill.sh check /tmp/stt-851-skill.json
   bash hosts/hyacinth/scripts/install-stt-vocabulary-skill.sh probe /tmp/stt-851-skill.json
   ```

   Bundle JSON privé 0600, hash déterministe, source commit et whitelist de trois
   fichiers publics (pas les tests, pas les données). Le helper vérifie le contenu
   local au HEAD mais ne vérifie pas un push distant : l'opérateur le fait avant
   livraison. `source_published_verified:false` ne doit pas être surinterprété.
3. **Après accord distinct pour cette livraison live**, utiliser le contexte exact :

   ```bash
   bash hosts/hyacinth/scripts/install-stt-vocabulary-skill.sh install /tmp/stt-851-skill.json \
     '<context-sha>' 'INSTALL-SKILL:<bundle-id>:<context-sha>'
   ```

   Le contexte lie bundle, checkout/branche/status suivi, config, maître et état de
   destination. Livraison sur CT113 via crocus, Python stdlib seulement. Vérification
   du lien `runtime/skills -> checkout agents réel`. Copie atomique d'UN dossier neuf
   avec stage hors racine skills ; aucun checkout/reset/pull/index/branche modifié,
   aucun autre skill copié/effacé. Un dossier existant différent, fichier inconnu ou
   symlink est refusé, jamais écrasé. Une copie identique est un no-op.
   La publication utilise `renameat2(RENAME_NOREPLACE)` sur Linux, sans fallback
   vers `os.rename` : même un dossier vide créé entre contrôle et publication est
   conservé. Primitive/filesystem non supportés = refus et nettoyage du stage.
   Les tests Marigold utilisent l'équivalent Darwin `renamex_np(RENAME_EXCL)`.
   Référence Linux : https://man7.org/linux/man-pages/man2/rename.2.html ; constantes
   et prototype Darwin : SDK `sys/stdio.h`.

La branche live peut encore ignorer ce nouveau dossier tant qu'elle ne contient pas
l'allowlist de `main`. Le code reste publié dans le dépôt canonique ; la livraison ne
prétend pas commiter/changer la branche live. Les créations ignorées ont besoin de
#846. Ne pas utiliser `hyacinth-apply`/sync globale pour contourner ces garde-fous.

`probe` charge le véritable outil natif de découverte/`skill_view` du source Hermes
installé, dans un HOME temporaire contenant seulement les trois fichiers du bundle.
Réseau bloqué, environnement sans clés, aucun chat/LLM/gateway chargé, aucun maître
personnel consulté ; la fixture est supprimée. Cette preuve de découverte et lecture
n'est ni une installation live ni une conversation réelle de maintenance.

Après livraison autorisée : vérifier hashes, PID/config/maître inchangés, puis
vérifier la découverte et `skill_view` dans Hermes. Le helper ne les sonde pas et
retourne `gateway_skill_discovery:not_probed`. Aucune promesse de slash command
déjà chargée, aucun redémarrage automatique si un refresh devient nécessaire.

## Données, sauvegarde et restauration

Données privées hors Git, sous `runtime/vocabulary/` :
- `dictionary.yaml` : maître, 0600 ; dossier 0700 ;
- `pending/<ID>.json` : candidats complets, 0600 ; dossier 0700 ;
- `dictionary.yaml.before-<ID>` : checkpoints locaux, 0600.

Skill réel sous le checkout `/root/c/agents/harness/hermes-runtime/skills/`, lien
runtime vers lui ; ne pas sauvegarder seulement le symlink. #846 doit couvrir le
contenu live (y compris ignoré/modifié), pending et checkpoints utiles, puis prouver
restore isolé sans lancer Hermes et sans écraser des données plus récentes. Cette
issue ne modifie ni Restic, ni préparation/schedule backup, ni secrets/Drive.
Tous les reports restent `recovery_certified:false` / `distant_backup_certified:false`
tant que cette preuve manque. Checkpoint local != sauvegarde distante vérifiée.

## Validation reproductible

```bash
# Venv de test contenant les dépendances verrouillées #849, pas le venv gateway.
<test-python> ../agents/harness/hermes-runtime/skills/productivity/stt-vocabulary-maintenance/scripts/test-maintenance.py
python3 tests/inventory/test-hyacinth-stt-vocabulary-skill.py
bash -n hosts/hyacinth/scripts/install-stt-vocabulary-skill.sh
git diff --check
```

Fixtures synthétiques, vraie validation/normalisation/BPE/writer communs : consultation,
proposition sans modification du maître, confirmation exacte/rejet/répétition,
révisions concurrentes, contexte changé, profils/configuration, pauses/doublons/import
500 termes/budgets/pagination, invalidités/aliases, rollback, permissions, données
ressemblant à du shell non exécutées, release altérée, worker réel isolé sans gateway.
Livraison : véritable Git jetable sur branche de revue sale, préservation d'un autre
skill ignoré, absence d'écrasement, whitelist/hash, contexte obsolète, stage nettoyé,
idempotence et aucune activation/config/maître modifiés.

### Preuves de cette réalisation

- 29 tests maintenance et 16 tests livraison ciblée, fixtures privées synthétiques.
  Les 16 tests livraison passent aussi sur Linux/Hyacinth dans un répertoire jetable
  contenant uniquement code + tests + wrapper shell, sans installation live.
- Non-régression : 100 tests existants exécutés, 99 réussis et un probe natif ignoré
  par sa suite faute de l'environnement requis. Total local : 145 exécutés, 144 réussis,
  un ignoré ; metadata/syntaxe shell/diff-check validés.
- Probe sur le véritable source Hermes de Hyacinth, HOME jetable, réseau bloqué :
  découverte du nom, lecture du SKILL et de sa référence réussies. Source natif
  `tools/skills_tool.py` SHA `0d47bda41ed9d1ec84856df3d336a42bb94161e89bd9a8b857e76ec76be9f7b7`.
- Trois reproductions de peer review corrigées et rejouées : writer coopératif qui
  ajoute alias/pinned pendant préparation, changement config pendant compilation,
  création concurrente d'un dossier vide avant publication. Refus et préservation
  vérifiés ; tests additionnels pour collision d'ID, édition de format, revue d'un
  pending existant, composant chargé incompatible et absence de fallback destructif.
- Preflight live read-only avant livraison : lien vers le checkout réel, branche de
  revue et fichiers suivis modifiés détectés ; aucun remplacement effectué.

### Livraison live approuvée du skill uniquement

Après confirmation séparée utilisateur : bundle revu
`581bac3f8abfbd9ebbfdafbdfd138da62bee7f05bede0b0b8e9f6b5f96527f96`, source
`agents f2a8352`, livré dans le checkout réel par le helper ciblé ; exactement les
trois fichiers attendus, hashes vérifiés, aucune autre copie/sync globale.

L'adaptateur **installé** compile le profil courant sans écriture : 46 tokens,
135 caractères, trois sélectionnés et quatorze exclus. Aucun prompt personnel
journalisé, aucun candidat pending créé ou appliqué. Découverte/`skill_view` natifs
sur le répertoire réellement installé, paramètres de skills de production respectés,
mais HOME auxiliaire jetable pour empêcher bootstrap/dedup dans le runtime gateway.
Skill et référence lus avec succès ; ce n'est pas encore une conversation Telegram
ou une preuve de chargement dans le processus gateway déjà actif.

Hashes avant/après identiques pour config, **tout le dossier vocabulary**, HEAD,
branche, diff des fichiers suivis et index du checkout live. Gateway toujours actif,
PID inchangé ; plugin STT toujours désactivé. Aucun restart, appel STT, édition du
maître personnel ou remplacement des changements live. Le dossier neuf peut rester
ignoré par la branche live historique : publication canonique dans Git vérifiée,
mais protection des fichiers live/ignorés via #846 toujours non certifiée.

La grille de dialogues est dans `references/workflow.md`. Revue structurelle/test
statique du dialogue du skill seulement ; pas une conversation LLM certifiée. #851 reste ouverte
pour la démonstration réelle et la recovery requises, sans masquer #850/#846.
