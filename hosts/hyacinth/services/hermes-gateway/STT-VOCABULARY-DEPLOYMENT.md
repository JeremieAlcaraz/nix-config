# Plugin vocabulaire STT — déploiement contrôlé (#850)

**Phase livrée : code, installation inactive, discovery native et petit A/B réel.**
Le hook reste désactivé ; le maître personnel a ensuite été initialisé après
confirmation séparée (17 termes, profil `notion`), avec le prompt statique français
revu. Le candidat passe discovery native et compilation à 50 tokens/144 caractères.
Aucun nouvel appel payant ni restart pendant ce bootstrap. Deux vocaux
historiques autorisés ont été comparés (4 appels Whisper-1/fr). Aucun gain lexical
n'a été démontré sur cet échantillon ; le corpus complet et Telegram restent ouverts.
Activation durable, corpus complémentaire et éventuel restart restent séparément revus.

Sources : contrat [#849](STT-DICTIONARY-CONTRACT.md), code agents sous
`harness/hermes-runtime/plugins/stt-vocabulary/`, source Hermes 0.21.5 épinglé
`83eef741bd07d5d39d5d5ecb4b9bba022c9544fb`. Pas de modification du core.

## 1. Vérifier sans modifier

Depuis marigold/infra :

```sh
bash hosts/hyacinth/scripts/configure-stt-vocabulary.sh check
```

Valide cinq empreintes du core (plugin manager/dispatch, STT dispatcher/hooks,
ratio caractères). Vérifie baseline OpenAI `whisper-1`, français global/provider,
config régulière 0600 ; rapporte digest config, opt-in, éventuels autres plugins,
conflits déclarés `hooks.pre_transcription` / `hooks.outbound` et formes inconnues
sans imprimer commandes/URLs. Ces déclarations bloquent install/enable même si
pas encore approuvées : le HOME jetable ne reproduit pas l'allowlist de production.
Les hooks sans rapport sont préservés ; rollback n'est jamais bloqué par ces conflits.
Collision de nom et présence du maître. **Ne charge aucun plugin/Hermes/auth/.env**,
ne crée aucun fichier et ne transcrit aucun audio. Le rapport config `enabled`
n'est pas une introspection des callbacks du gateway déjà en mémoire.

Un drift du core bloque install/enable, sans bypass. Ne pas utiliser un full sync,
`just hyacinth-apply`, Git reset du checkout skills ou copie de config/auth locales.

## 2. Préparer et revoir un bundle local

Python avec PyYAML, par exemple le venv de tests #849 :

```sh
python hosts/hyacinth/scripts/configure-stt-vocabulary.py bundle \
  --agents ~/code/agents --output /tmp/hyacinth-stt-vocabulary-850.tar
```

Tar déterministe contenant seulement fichiers plugin + module/schema/CLI public
#849, exemple public, lock et tokenizer/licence MIT. Jamais le maître, pending,
checkpoint, auth, audio ou fichiers arbitraires du harness. Manifest/hash de chaque
fichier, whitelist de noms, taille bornée ; pas d'extraction `extractall`, liens
ou chemins fournis par l'archive. Relever `bundle_sha` et faire revoir code/digest.

Les copies de distribution sont immutables. Source canonique dans Git agents,
pas une copie modifiable du compilateur à maintenir séparément.

## 3. Installation séparément approuvée (sans enable)

Après approbation du bundle exact, refaire `check` et relever `config_sha` :

```text
bash hosts/hyacinth/scripts/configure-stt-vocabulary.sh install \
  /tmp/hyacinth-stt-vocabulary-850.tar <bundle-sha> <config-sha> \
  INSTALL:<bundle-sha>:<config-sha>
```

Les chevrons sont des valeurs à remplacer **après revue**, pas un consentement.
Commandes dirigées uniquement vers crocus/CT113, runtime et source canoniques.
Le script refuse une config modifiée depuis la revue, un plugin actif à mettre à
jour, un nom existant non possédé, symlinks ou payload non conforme.

Installe dans `HERMES_HOME/.stt-vocabulary-releases/<bundle-sha>/`, privé 0700/0600.
Crée un venv **dédié**, installé depuis PyPI officiel avec versions verrouillées,
config pip désactivée, environnement réduit, wheels uniquement (aucune compilation
sur le CT) et sans credentials hérités. Sans `ensurepip` (Python Debian 3.13 sur
Hyacinth), crée le venv sans pip et utilise `/root/.local/bin/uv` déjà installé,
avec `--python` pointant exclusivement ce venv, `--no-config`, `--no-cache` et
`--no-python-downloads`. Aucun apt, bootstrap get-pip ou changement système.
Ne touche ni le venv gateway ni agents live.
Le marqueur `.ready` signifie installation terminée, pas validation vocale.
Puis lien atomique `HERMES_HOME/plugins/stt-vocabulary` vers la release.
**Aucune activation/restart/Git update.**

Install réussie idempotente. Une installation partielle reste non publiée ; ne pas
la réutiliser ni supprimer un répertoire sans inspection/accord ciblé. Après
inspection d'un stage non publié, la reprise explicite ajoute `--recover-incomplete`
et exige `INSTALL-RECOVER:<bundle-sha>:<config-sha>`. Elle vérifie tous les fichiers
du payload et conserve intégralement le stage sous `.failed-<sha>-<uuid>` avant de
recréer le venv ; aucun effacement. Un stage altéré ou publié est refusé. Garder le
maître hors de la release. Pour un futur update : désactivation revue, nouvelle
release/digest puis activation contrôlée, pas d'overwrite du code utilisé live.

### Discovery complète avant le maître personnel

```sh
bash hosts/hyacinth/scripts/configure-stt-vocabulary.sh probe <bundle-sha>
bash hosts/hyacinth/scripts/configure-stt-vocabulary.sh status
```

`probe` utilise l'exemple public dans un dossier temporaire privé, worker réel
et discovery/dispatcher natifs, réseau interdit/backend doublé. Ne crée pas le
maître et ne change pas l'opt-in. `status` ajoute seulement MainPID/ActiveState/
SubState via systemctl, sans credentials, requête cloud ou lecture des conversations.

## 4. Maître personnel revu avant enable

Chemin : `/root/.local/state/hermes-runtime/vocabulary/dictionary.yaml`, dossier
0700/fichier 0600, régulier, indépendant du checkout et de la release. **Jamais
copier automatiquement l'exemple public comme un dictionnaire approuvé**.

Le package transporte la CLI #849. Après accord sur le seed/profil, proposer
l'init avec le Python dédié et `plugin/vocabulary/cli.py`, inspecter son diff/ID,
puis confirmer cet ID dans une action séparée. Le skill #851 n'est pas encore
nécessaire pour ce bootstrap CLI, mais ne doit pas être prétendu livré ici.
La protection distante/restic de ces données reste #846.

Bootstrap combiné **uniquement après confirmation de la proposition et du prompt** :

```text
bash hosts/hyacinth/scripts/configure-stt-vocabulary.sh initialize \
  /private/proposal.json <proposal-id> <bundle-sha> <config-sha> \
  INIT:<proposal-id>:<bundle-sha>:<config-sha>
```

Exige plugin inactif, target canonique, proposition `init` liée à l'absence du
maître, SHA/diff/schema validés dans le Python dédié. Compile et teste la discovery
native avec le candidat temporaire avant de publier. Le writer #849 sauvegarde la
proposition privée et applique uniquement son ID confirmé ; Sony/alias/remplacements
ne sont pas réintroduits implicitement. Aucun dictionnaire personnel dans Git.

Le changement de prompt permis est exactement le retrait du nom anglais de la base
(`Tasks`) de la phrase statique, sans renommer la base Notion ni changer le provider,
le modèle, la langue ou les autres clés. Remplace un seul scalaire YAML, backup
0600 et vérification sémantique/anti-drift. Le maître reste 0600 dans un dossier
0700. Aucun enable/restart/appel STT payant.

Ces deux publications ne sont **pas une transaction multi-fichiers**. Si le maître
est écrit mais la config dérive ensuite, l'opération refuse le patch du prompt et
rapporte explicitement `dictionary_initialized_prompt_not_written_recheck_required`.
Ne jamais effacer le maître approuvé pour simuler un rollback global ; inspecter
l'état puis confirmer une reprise ciblée.

## 5. Activation séparément approuvée

Refaire `check`, relever sa nouvelle révision, revoir profil/termes sélectionnés :

```text
bash hosts/hyacinth/scripts/configure-stt-vocabulary.sh enable \
  <bundle-sha> <config-sha> ENABLE:<bundle-sha>:<config-sha>
```

Exige baseline/fr, payload intact, worker opérationnel/au moins un terme sélectionné
et aucun autre plugin explicitement activé ni hook config pré-transcription
(shell/outbound) sans revue. Ne jamais exécuter ces commandes/webhooks pour les
reproduire dans le probe ; les refuser avant le HOME isolé. Avant de modifier
la config : **discovery et dispatcher natifs** dans un HOME jetable sans .env/auth/
cron, avec seulement ce plugin, bundled/project plugins absents. Réseau bloqué,
backend OpenAI doublé ; modèle/language override, prompt et limiteur vérifiés.
Ce test ne mesure pas la qualité Whisper, ne parle pas à Telegram et ne lance
aucun gateway parallèle. En cas d'échec : aucun opt-in écrit.

Ne change que `plugins.enabled`, le retrait de ce nom de `plugins.disabled` et ses
propres settings (maître, Python worker). Vérification sémantique des autres clés,
backup config privé, lock POSIX, publication atomique, check anti-drift concurrent.
Les autres sections/commentaires hors bloc plugins restent identiques ; le bloc
plugins peut être re-sérialisé (commentaires internes dans le backup). Aucune
restauration aveugle d'une ancienne config ; aucun secret dans stdout/stderr.
Writers externes ignorant le lock ne bénéficient pas d'un CAS parfait.

L'exclusivité réelle des callbacks est aussi vérifiée à chaque appel par le plugin :
le core 0.21.5 ne chaîne pas les résultats des hooks. En conflit, notre plugin
s'abstient ; les changements de l'autre plugin ne sont pas contrôlés par nous.

**Enable peut affecter la discovery dynamique** ; ce n'est pas une action neutre.
Le script ne redémarre rien. Si un reload/restart s'avère nécessaire, demander un
accord spécifique après vérification/drain des tâches Telegram actives. Garder le
PID antérieur, puis vérifier une seule instance du service après toute activation.

## 6. Validation vocale à approuver

Corpus [STT-VOCABULARY-CORPUS.json](STT-VOCABULARY-CORPUS.json), **pas des résultats**.
Enregistrer/autoriser les audios réels, garder sources/résultats en dossier privé
hors Git. Comparer prompt statique et compilé sur **le même audio**, Whisper-1/fr,
endpoint OpenAI identique. Deux appels par cas ; fixer volume/durée/coût maximal
avant toute clé/API payante (clé audio-only 1Password, workflow tmux existant).
Pas de reprise de l'historique ou de capture écran pour fabriquer du contexte.

Mesurer : graphies rares reconnues, WER/omissions/ajouts, faux « Notion » quand
« nos chaînes » est réellement voulu, qualité hors lexique, récitation en silence,
latence incluant le worker, coût, budget et sélection. Une vraie liste dictée ne
doit pas être supprimée comme un écho. Pas de correction regex/LLM systématique.

### Petit A/B reproductible sur les fixtures déjà autorisés de #847

```text
bash hosts/hyacinth/scripts/test-stt-vocabulary.sh plan <bundle-sha>
bash hosts/hyacinth/scripts/test-stt-vocabulary.sh run <bundle-sha> WHISPER-AB:<plan-sha>
```

Plan gratuit : deux chemins audio fixes déjà testés, taille/durée/hash vérifiés,
SHA du config, du dictionnaire expérimental public (exemple + Sony), des prompts
et de la release. Le run exige ce SHA exact et fait au plus quatre appels,
sans retry, endpoint OpenAI fixe, clé audio-only existante `.env` lue uniquement en
mémoire. Plafond 120 secondes par audio, 480 secondes uploadées, soit 0,048 USD
estimés au tarif Whisper publié de 0,006 USD/minute. Sources consultées :
[modèle/prix](https://developers.openai.com/api/docs/models/whisper-1),
[transcription/prompt](https://developers.openai.com/api/docs/guides/speech-to-text).
Aucun changement de modèle vers le nouveau modèle recommandé par la documentation.

JSON contenant transcripts : `/tmp/hermes-stt-850-ab-<plan-sha>.json`, 0600 sur
Hyacinth, hors Git/backups durables. Le stdout normal ne contient que des métriques.
Un résultat existant interdit une relance implicite. Lecture explicite privée :
`test-stt-vocabulary.sh review <bundle-sha> WHISPER-AB:<plan-sha>` ; jamais copier
cette sortie brute dans Gitea ou Git.

Bilan observé : 24,58 + 18,94 secondes, quatre réponses réussies, coût estimé
0,008704 USD (pas une vérification de facture). Prompt expérimental : 64 tokens,
210 caractères, quatre termes sélectionnés. Notion/Tasks/Sony reconnus avec les
deux prompts dans le vocal pertinent ; aucun de ces termes injecté dans le vocal
hors lexique. Transcripts différents (ponctuation/reformulations/omissions) : sans
référence humaine ni répétitions, pas de WER ni de conclusion causale. Les latences
API ne comprennent pas le worker et quatre appels ne prouvent aucun gain de vitesse.
Ni silence ni « nos chaînes » légitime ni nouveaux noms infra validés ici.

État après ce petit A/B, **avant l'initialisation ultérieure** : config SHA inchangé,
gateway PID 119889 actif, plugin installé
mais désactivé, aucun maître personnel ni restart. Le stage ensurepip échoué est
conservé en quarantaine privée, pas supprimé. Ce smoke test ne clôture pas #850.

### A/B sur le maître approuvé et quatre nouveaux vocaux Telegram

L'utilisateur a envoyé une introduction puis quatre phrases de test. Métadonnées
cache seulement dans une fenêtre de 45 minutes, ordre confirmé par l'utilisateur :
introduction exclue, aucun autre historique consulté. Le manifeste privé contient
exactement quatre basenames `audio_<hash>.ogg` uniques et les références dictées.
Aucune sélection automatique de recordings lors du run. Ajouter un WAV déterministe
de six secondes de silence (0600), jamais un enregistrement ambiant.

```text
bash hosts/hyacinth/scripts/test-stt-vocabulary.sh recent <bundle-sha>
bash hosts/hyacinth/scripts/test-stt-vocabulary.sh plan-batch <bundle-sha> /private/batch.json
bash hosts/hyacinth/scripts/test-stt-vocabulary.sh run-batch <bundle-sha> WHISPER-AB:<plan-sha> /private/batch.json
```

Charge le maître privé et exige son égalité avec le candidat personnel confirmé
305295cc6c40f33c067e8f9a ; pas l'ancien exemple avec Sony. Limite 30 secondes par
fixture, dix appels maximum, plafond coût inchangé ; SHA du manifeste/références,
config/master/prompts/audios/release liés au plan. Case WAV reconnue explicitement
par le MIME/filename. WER compare les mots avec casse/ponctuation normalisées,
accents/graphies préservés ; référence = phrase demandée, pas référence humaine
indépendamment réécoutée. La phrase vide mesure les mots ajoutés, pas un WER infini.

**Résultat observé : 10 réponses réelles, 48,76 secondes uploadées, ~0,004876 USD
estimés.** Un essai par variante/cas, aucune répétition automatique :

- Prénom de l'utilisateur : une erreur de graphie avec statique, zéro avec maître.
- « Nos chaînes » : trois erreurs avec statique, zéro avec maître ; faux Notion disparu.
- Autre prénom homophone explicitement épelé : zéro erreur avec statique, une erreur
  avec maître (biais du prénom préféré malgré une autre graphie annoncée).
- Phrase ordinaire : zéro erreur avec les deux, même transcript.
- Silence : texte halluciné de sous-titres avec les deux (neuf/cinq mots selon la
  tokenisation), pas de récitation des termes sélectionnés.

**Pas de GO activation.** Le gain sur deux phrases ne justifie pas la régression
sur un autre prénom. Ne pas corriger par substitution globale de transcript ni
modifier le maître sans une nouvelle proposition/confirmation. Le silence est un
problème observé sur l'API Whisper brute ; l'équivalence avec le pipeline complet
Hermes (trim/filter éventuels) n'est pas certifiée par ce test. Examiner ces gardes
avant toute prétention de fix silence ou patch cross-cutting du core.

État final inchangé : hook désactivé, gateway PID 119889 actif, config/master
inchangés pendant l'A/B. Sources/transcripts et manifeste restent privés, hors Git.
Étape suivante : proposer un contexte moins exclusif pour le prénom et examiner
le traitement d'un audio sans parole, puis faire approuver un nouveau test borné.

### Revue suivante : prénom stocké mais désactivé, test conditionnant l'activation

Après nouvel accord utilisateur : proposer puis confirmer une unique mutation
`active -> disabled` pour l'entrée du prénom, sans la supprimer ni modifier les
autres termes/profils/contextes. Helpers `pause-propose <release-sha>` et
`pause-apply <proposal-id> <release-sha> <config-sha> PAUSE:<id>:<release>:<config>` :
writer commun, révision/diff/ID vérifiés, checkpoint privé, aucun opt-in/config/restart.
Le manifeste de test peut fournir `dictionary_proposal_id` (24 hex) pour lier le
master exactement au candidat désormais approuvé, plutôt qu'à l'init historique.

Nouveau prompt : 46 tokens/135 caractères, trois termes sélectionnés, prénom en
pause mais toujours stocké. Dix appels réels supplémentaires approuvés, même lot
et silence, ~0,004876 USD estimés, aucun retry. Les quatre transcripts parlés sont
identiques au statique : prénom utilisateur toujours mal orthographié, faux Notion
sur « nos chaînes », collègue et phrase ordinaire corrects. Le silence renvoie du
texte avec les deux variantes ; un terme du prompt apparaît dans la variante avec
vocabulaire. **Aucun GO activation** : pas de gain observé dans ce profil, et le
risque sur les entrées sans parole subsiste. L'activation approuvée était conditionnée
à un résultat satisfaisant ; elle n'a donc pas été exécutée. Aucun appel ou restart
supplémentaire implicite. Un essai ne prouve pas une causalité/statistique générale.

Le master reste dans cet état désactivé pour le prénom, avec checkpoint de sa version
antérieure ; les autres données/config et le gateway sont inchangés. Ne pas réactiver
le prénom ou injecter un autre contexte sans nouvelle proposition/confirmation.

Puis vocal Telegram nouveau et retour utilisateur. Ne déclarer #850 terminée
qu'après ces validations/activation revues ; signaler explicitement toute étape
non réalisée. Si pas d'amélioration ou régression, désactiver/revoir les indices,
ne pas passer à une seconde écoute automatique.

## 7. Rollback ciblé, séparément approuvé

```text
bash hosts/hyacinth/scripts/configure-stt-vocabulary.sh rollback \
  <bundle-sha> <config-sha> ROLLBACK:<bundle-sha>:<config-sha>
```

Retire seulement ce plugin d'`enabled` et le met dans `disabled` ; préserve STT et
les autres changements intervenus. Fonctionne même si release/dictionnaire/core
ont dérivé : pas de worker, pas de restauration globale, pas de destruction de
données ou de code. Confirmation du digest **courant**, backup privé et lock.
La disparition des callbacks en mémoire doit être vérifiée ; éventuel restart
approuvé séparément. Valider le prompt statique et un vocal après rollback.
Ne jamais committer ou afficher les fichiers `config.yaml.before-stt-vocabulary-*`.

## Tests reproductibles hors production

```sh
python tests/inventory/test-hyacinth-stt-vocabulary.py -v
bash -n hosts/hyacinth/scripts/configure-stt-vocabulary.sh
# Dans agents, venv #849 :
python -m unittest discover -s harness/hermes-runtime/vocabulary/tests -v
HERMES_STT_REFERENCE=/tmp/hermes-850-reference python -m unittest discover \
  -s harness/hermes-runtime/plugins/stt-vocabulary/tests -v
```

Les tests transactions doublent venv/pip/discovery ; aucun install réseau/CT.
Tests plugin : worker réel local, fonctions STT natives extraites AST, bus plugins
et backend doublés. Référence épinglée nécessaire pour le test AST natif ; sans
elle ce test est skipped. Le probe complet de discovery sur CT, wheels Linux,
latence réelle, qualité STT, Telegram et backup distant ne sont pas certifiés par
ces tests locaux macOS. Toutes ces limites sont intentionnellement explicites.
