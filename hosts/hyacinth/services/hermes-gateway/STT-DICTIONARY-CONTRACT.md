# Dictionnaire STT — contrat offline v1 (#849)

Parent #848 ; composant dictionnaire #849 ; intégration #850 ; maintenance #851.
Le code est dans le dépôt `agents`, sous `harness/hermes/vocabulary/`.
Son README contient le schéma, l'API/CLI, les dépendances verrouillées et les tests.

**Livraison offline seulement.** Aucun changement de `config.yaml`, `.env`,
secret, skill live, provider ou service Hyacinth. Whisper-1/fr reste validé.
Aucune branche créée ; préserver le checkout live existant lors du futur raccord.

## Ownership et chemins

| Élément | Source canonique / propriétaire |
|---|---|
| Module/CLI, schéma YAML, exemples publics, tokenizer et tests | Git `agents`, `harness/hermes/vocabulary/` |
| Contrat host-first et activation future | Git `infra`, ce dossier |
| Dictionnaire personnel | Runtime Hyacinth : `/root/.local/state/hermes-runtime/vocabulary/dictionary.yaml` |
| Propositions non appliquées | `/root/.local/state/hermes-runtime/vocabulary/pending/<id>.json` |
| Checkpoints avant écriture | `/root/.local/state/hermes-runtime/vocabulary/dictionary.yaml.before-<id>` |
| Lock des writers | `/root/.local/state/hermes-runtime/vocabulary/dictionary.yaml.lock` |

Les chemins runtime sont proposés et contractualisés pour #850/#846 : **ils ne
sont pas créés ni activés dans #849**. Données privées hors checkout Git ; dossier
0700, fichiers 0600. Ne pas exporter le dictionnaire personnel dans une fixture.
Le fichier exemple n'est jamais copié automatiquement sur le runtime.

## Contrat du compilateur consommé par #850

```python
report = vocabulary.compile_prompt(
    vocabulary.load(dictionary_path),
    profile=None,          # Profil global explicitement actif dans le YAML.
    base_prompt=hook_prompt,  # Prompt statique entrant, inclus dans le budget TOTAL.
    max_tokens=223,
    max_chars=896,
)
# report['prompt'] est un candidat. Seul l'adaptateur #850 pourra l'injecter.
```

- Noyau `common` + profil explicitement choisi, sans historique/écran/chat_id.
- Phrases de contexte puis graphies actives complètes : pinned, priorité,
  noyau commun à égalité, graphie et ID pour une sélection déterministe.
- Aliases utiles à la recherche, jamais à la réécriture des transcriptions.
- Comptage exact BPE multilingue Whisper, asset officiel local vérifié par hash.
  Budget conservateur de 223 tokens utiles (startofprev dans la demi-fenêtre de
  224 du Whisper open source), pas une assertion du fonctionnement interne API.
- Garde-fou additionnel 896 caractères pour le limiteur Hermes 0.21.5 (224 × 4).
  Vérifier que cette valeur est toujours vraie pour la version réellement
  installée au moment de #850, **pas de patch du core** pour la contourner.
- Ne jamais concaténer le prompt statique après compilation. Doublons de phrases
  identiques supprimés ; pas de déduplication sémantique ou de reformulation.
- `report` expose le budget, les termes sélectionnés et les motifs d'exclusion.
  Un épinglage n'est pas une promesse d'inclusion dans un budget saturé.
- Si contexte seul trop long : erreur, pas de troncature. Dictionnaire
  absent/invalide, erreur tokenizer/lecture/compilation → #850 garde le prompt
  statique validé, sans changer provider/modèle/langue ni repli cloud implicite.

## Contrat de maintenance consommé par #851

Un module commun pour validation/import/recherche/configuration et mutations :
`make_proposal` → `save_proposal` → aperçu/revue utilisateur → `apply_proposal`
avec l'ID exact. Le futur skill doit demander l'accord dans **un tour séparé**,
ne pas confirmer enchaîné après `propose`.

La proposition lie une cible, un candidat, un diff et la révision brute du YAML.
Les propositions modifiées/périmées échouent ; un replay sans changement est un
no-op. Tous les writers coopèrent via un lock POSIX ; publication atomique,
checkpoint privé avant écriture. Une correction observée n'est jamais un write
implicite. Un rollback est une nouvelle proposition, pas une restauration aveugle.
Le CLI local n'est pas une authentification multi-utilisateur ; ne pas l'exposer
sur le réseau. Les edits manuels qui ignorent le lock ne bénéficient pas d'un CAS
parfait : passer par les mêmes fonctions, pas une seconde implémentation.

## Raccord durable à #846 (non certifié ici)

#846 conserve la responsabilité du versioning des skills réels et des backups.
Lors de #850/#851, ajouter/vérifier la couverture du **contenu réel** du dossier
runtime vocabulary : maître, pending et checkpoints ; les locks ne sont pas des
données à restaurer. Vérifier un restore isolé, ses permissions et la recompilation
avant de prétendre que le dictionnaire est récupérable après perte de Hyacinth.
Les checkpoints locaux testés dans #849 ne prouvent pas une sauvegarde distante.

## Validation livrée / différée

#849 : tests offline du schéma, Unicode, CSV/duplicates, conflits d'aliases,
profils/statuts/priorités, BPE vérifié contre dix résultats du tokenizer upstream,
fixture de 500 entrées, frontières tokens/caractères, prompt statique dans le budget,
propositions/confirmation, writes concurrents, crash de publication, rollback et
CLI bout en bout. Dépendances installées seulement dans un venv temporaire local.

#850 : tests sur le core installé et corpus autorisé réel, échos/omissions,
coût/latence et validation Telegram. Appels payants et activation/restart éventuel
restent à approuver séparément. #851 : parcours conversationnel français et preuve
de durabilité avec #846. Aucun de ces tests live n'est déclaré réussi ici.

## Fondements de la recherche initiale

Le dictionnaire stocké peut dépasser le budget envoyé à chaque appel : Whisper-1 accepte un prompt de vocabulaire limité, et les tokens ne correspondent pas aux mots. Le hook Hermes `pre_transcription` reçoit notamment le fichier audio, le provider, le modèle, la langue et le prompt, mais pas de transcription ni d'historique de conversation. Il ne faut donc pas promettre une sélection selon le contenu du vocal sans couche supplémentaire et revue de confidentialité.

Les aliases servent à rechercher des candidats ; les remplacements automatiques peuvent déformer une phrase légitime. Évaluer sur des vocaux autorisés les noms, omissions, faux remplacements, échos du lexique, latence et coût, en gardant le même audio, modèle, langue et prompt pour les comparaisons. Ne transmettre ni secrets ni historique complet pour construire le prompt. Les recommandations initiales étaient une étude, pas une preuve de déploiement ou de sauvegarde.

Sources consultées le 6 octobre 2026 : [guide OpenAI speech-to-text](https://developers.openai.com/api/docs/guides/speech-to-text), [Raycast Dictation](https://manual.raycast.com/ai/dictation), [dictionnaire Wispr Flow](https://docs.wisprflow.ai/articles/4052411709-teach-flow-your-words-with-the-dictionary) et [OpenWhispr](https://github.com/OpenWhispr/openwhispr) (commit `f770e9211719a6e28d0578b480d8a23dea79d7ff`). Les limites propres à chaque produit ne sont pas des garanties pour Whisper ou Hermes.

## Références
- [Whisper upstream épinglé](https://github.com/openai/whisper/tree/86098128c0b4f24f0e2aa2994de830614b474227),
  `whisper/tokenizer.py` / `whisper/decoding.py` ; BPE MIT et attribution dans agents.
- Issues : #846 (backup), #847 (STT validée), #848 (epic), #849/#850/#851.
