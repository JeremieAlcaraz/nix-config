# Dictionnaire STT Hermes — recherche du 6 octobre 2026

Statut : recommandations à revoir, pas une implémentation. Le STT validé reste
OpenAI `whisper-1` en français (#847 fermée). Aucun changement production pendant
cette recherche. La protection/version des skills (#846) reste séparée.

## Résultat essentiel

La taille du dictionnaire **stocké** n'est pas le budget de contexte du modèle.
Un fichier personnel peut contenir des centaines/milliers d'entrées ; Whisper-1
ne prend en compte qu'environ 224 tokens de prompt à chaque appel. Les noms rares,
accents et séparateurs consomment plusieurs tokens : tokens ≠ mots.
Transmettre un dictionnaire entier ne garantit pas sa prise en compte.

## Applications étudiées et niveau de preuve

### Raycast

Source officielle : https://manual.raycast.com/ai/dictation

- Vocabulaire transmis au modèle ; jusqu'à 50 mots, 20 caractères par mot.
- Instructions personnalisées distinctes, styles et nettoyage de transcription.
- App Context transmet application, champ et texte visible proche ; ce contexte
  est éphémère selon la documentation.
- Ne pas assimiler les instructions stylistiques de Raycast aux prompts Whisper-1,
  qui sont des indices de transcription, pas des instructions de chat.

Inspection statique autorisée de Raycast **2.6.3.0**, uniquement ses ressources :
`/Applications/Raycast.app/Contents/Resources/macos-app_RaycastDesktopApp.bundle/Contents/Resources/`.
Le frontend `dictation-settings-view-CruihLHQ.js` confirme 50 entrées uniques et
20 caractères. `backend/index.mjs` stocke `customVocabulary` dans les paramètres
locaux et migre d'anciennes valeurs. Cela ne révèle pas le modèle serveur ni le
prompt final : aucune interception réseau, aucun historique/secret utilisateur,
aucune modification de Raycast.

### Wispr Flow

Source : https://docs.wisprflow.ai/articles/4052411709-teach-flow-your-words-with-the-dictionary

- Entrées simples et corrections explicites « mauvaise forme → forme souhaitée ».
- Corrections desktop : mots entiers, casse ignorée, expression la plus longue
  prioritaire, remplacement littéral non sensible à la langue. L'éditeur prévient
  de ne pas mapper des expressions qu'on souhaite parfois laisser intactes.
- Limites publiées par champ : 60 caractères desktop/Android, 59 iOS.
  Pas de maximum total établi par cette page ; ne pas inventer un « illimité ».
- Import/autolearning évoqués, édition/suppression, déduplication et synchronisation.
- La doc ne dévoile pas la sélection des termes ni l'ASR/backend serveur.

### OpenWhispr (open source)

Dépôt : https://github.com/OpenWhispr/openwhispr
Arbre main observé : `f770e9211719a6e28d0578b480d8a23dea79d7ff`.
Fichiers consultés :
- `src/utils/dictionaryPromptCap.js` : budget adapté au backend, avertissement sur
  la fenêtre Whisper, coupure à une frontière d'entrée. Les budgets caractères
  sont des heuristiques de ce projet, pas des contrats universels d'API.
- `src/utils/dictionaryKeywords.js` : canal keywords pour certains modèles plus
  récents ; non applicable à notre `whisper-1` actuel.
- `src/utils/dictionaryEchoFilter.js` : détection de récitations/boucles du lexique.
  Ce sont des heuristiques ; une vraie phrase utilisant ces mots ne doit pas être
  supprimée aveuglément.
- `src/services/DictionaryService.ts` : entrées manual/learned, identifiants,
  timestamps et suppressions suivies pour la sync.
- `src/helpers/dictionaryImport.js` : import mots par ligne ou virgules.

### OpenAI

https://developers.openai.com/api/docs/guides/speech-to-text

Whisper-1 supporte les indices de vocabulaire via prompt ; limite 224 tokens.
Des modèles de transcription plus récents disposent d'autres capacités, mais
le choix validé de Whisper-1 n'est pas remis en cause par cette recherche.

## Compatibilité réelle avec Hermes 0.21.5

Sources locales : `website/docs/user-guide/configuration.md` (Transcription prompt),
`website/docs/user-guide/features/hooks.md` (pre_transcription),
`tools/transcription_command.py`, `agent/transcription_provider.py`.

- `stt.prompt` : natif, déjà transmis à OpenAI.
- Hook plugin `pre_transcription` : peut construire un prompt par appel et
  modifier prompt/language/model. Pas de modification du core nécessaire.
- Le hook reçoit fichier/provider/model/language/prompt/source ; **pas** le
  transcript (pas encore produit), ni un identifiant de chat/son historique.
  Ne pas promettre une sélection fondée sur le vocal ou la conversation sans
  une couche supplémentaire et des frontières de confidentialité explicites.
- Le limiteur natif coupe approximativement par caractères (224 × ratio), à la
  fin de la chaîne. Ce n'est pas un comptage exact du tokenizer Whisper.
- Skill seul : gestion du dictionnaire, pas injection avant STT par magie.
- Réécoute/correction après STT : provider plugin dédié possible avec le registre
  TranscriptionProvider. Aucun hook post_transcription dédié n'a été établi.

## Architecture recommandée : graduelle, fichier personnel unique

1. **Dictionnaire maître YAML**, indépendant du skill : graphie canonique, aliases
   observés, profil/domaine, priorité/épinglage, statut actif/pending, provenance.
   Un alias sert d'abord à trouver un candidat, pas à imposer un remplacement.
2. **Petit noyau + profil actif explicitement choisi** : personnes/outils usuels,
   puis Notion/infra/fitness selon le profil. Le reste reste stocké et consultable.
3. **Compiler un prompt court avec un tokenizer compatible Whisper** : budget
   explicite, entrées complètes, priorités ; signaler les termes non sélectionnés.
   Ne pas tronquer silencieusement une longue liste, ni compter seulement les mots.
4. **Plugin pre_transcription** : lire le fichier et injecter la sélection à chaque
   appel. Si lecture/validation échoue, conserver le prompt statique validé.
   Pas de nouvelles bases, embeddings, mémoire parallèle ou lecture écran.
5. **Skill de maintenance** : ajouter/importer/chercher/modifier après aperçu et
   accord ; déduplication, revue des conflits et des faux amis, test de vocaux.
   Propositions issues de corrections utilisateur en pending, jamais auto-validées.
6. **Extension facultative après preuve du besoin** : première transcription,
   recherche locale de candidats pertinents dans le gros dictionnaire, deuxième
   transcription du même audio avec indices ciblés. Maximum une relance,
   coût/latence explicites et résultat initial conservé pour comparaison.
   La similarité orthographique/phonétique seule ne prouve pas une erreur.

Les corrections littérales globales à la Wispr Flow sont techniquement possibles
mais déconseillées par défaut pour « nos chaînes → Notion ». Proposer/revoir les
ambiguïtés ; si une règle est activée, la limiter à un profil et tester aussi une
phrase où « nos chaînes » est réellement voulu. Une réécriture LLM systématique
peut gommer des détails (observé sur le test gpt-4o-transcribe) : ne pas la confondre
avec une transcription fidèle.

## Évaluation et limites

- Corpus autorisé : noms isolés et contextualisés, profils variés, bruit/silence,
  vocaux contenant volontairement les formes ambiguës, mots hors dictionnaire.
- Mesurer reconnaissance des noms, omissions, ajouts erronés, faux remplacements,
  qualité hors vocabulaire, latence, coût, budget tokens et termes sélectionnés.
- Comparer sur le même audio/modèle/langue et avec le même prompt ; documenter
  les différences restantes entre implémentations.
- Évaluer l'écho du lexique sans supprimer une vraie liste dictée.
- Pas de garantie que toutes les entrées d'un grand fichier améliorent tous les
  appels ; pas de contournement magique du budget Whisper-1.
- Seuls les termes sélectionnés sont envoyés à OpenAI ; exclure les secrets et
  ne pas transmettre l'historique entier pour fabriquer du contexte.
- Sauvegarde/version du dictionnaire à raccorder explicitement au futur chantier
  #846. Tant que ce raccord manque, ne pas annoncer une protection automatique.
