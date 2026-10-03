# #829 — Résultats laboratoire Panerelay standard (partiels)

## Environnement observé

- Agent Browser global : 0.38.1 ; Panerelay extension/Native Host : 0.11.1. Matrice spécifique, pas héritée de la baseline upstream 0.33.0.
- Chromium explicitement sélectionné : `/Applications/Chromium.app/Contents/MacOS/Chromium`.
- Profil neuf : `/tmp/poc829-standard-35rvz9go/profile`, PID navigateur 40796.
- Chromium quotidien PID 97278 non attaché et arguments inchangés au préflight.
- Host 60517 → launcher 60105 → navigateur laboratoire 40796 ; une seule inscription Panerelay, identifiant `fccc9aff-051a-4daf-954a-ba2d6e50c1a6`.
- Manifeste Native Messaging ajouté seulement sous le user-data-dir laboratoire pour corriger Bridge offline. Host/extension même version ; doctor Host et provider réussis.
- Setup `--agent-browser --no-cli`, sans `--global-default` : création de `~/.agent-browser/config.json` contenant seulement le plugin. Provider par défaut toujours non défini, configuration Pi inchangée, autres fichiers inventoriés inchangés (inventaire privé avant/après conservé hors Git dans le dossier laboratoire).

## Consentement et transport

Consentement humain Current tab sur Lab A confirmé par l'utilisateur via supervision. All-tabs non activé par l'agent. Aucun chat Codex utilisé.

Session de préparation : `poc829-launch-35rvz9go` (lancement direct isolé, pas une preuve Panerelay).
Session de contrôle : `poc829-pane-a-35rvz9go`, créée via `agent_browser` avec `--provider panerelay`, `sessionMode:fresh` et `/tmp/poc829-standard-35rvz9go/provider.json`.
Ce fichier explicite configure le plugin standard via `/usr/bin/env PANERELAY_BROWSER_ID=<identifiant exact> <native-host> --agent-browser-plugin`. Pas de modification du provider ni de pilote navigateur bash. Identifiant exact vérifié avant connexion ; pas de sélection implicite par famille.

## Preuves tool-only

| Commande sur session Panerelay | Résultat observé |
| --- | --- |
| `tab list` | Un seul onglet `[t1] Lab A`, `http://127.0.0.1:51592/?tab=A` |
| `snapshot -i` | Titre Lab A, champ `Valeur test` = initial, bouton Incrémenter |
| `fill @e3 POC829-test-A` | Succès, session réutilisée, pas de relance signalée |
| `click @e2` | Succès, page toujours Lab A |
| `snapshot` | Champ = `POC829-test-A`, compteur = `1` |

Ces résultats prouvent le parcours terminal Pi → Agent Browser 0.38.1 → Panerelay → fixture A pour lecture/saisie/clic. Ils ne prouvent pas l'exclusion d'un onglet tiers absent de ce scénario ni le focus OS.

## Non testé / restant

- L01 sans grant : non testé avant le grant confirmé (ne pas reconstruire une preuve rétroactive).
- L02 current-tab : A visible vérifié ; B/C et exclusion même origine non testés.
- L03 interactions synthétiques : PASS pour ce scénario précis.
- L04 création refusée sous current-tab : non testé.
- L05 all-tabs, L06 multi-sessions, L07 focus OS/tab visible, L08 création inactive, L09 fermeture seul onglet agent, L10 libération partielle, L11/L12 révocation et reconnexion : non testés.
- L13 Chromium/Canary simultanés : non testé.
- L14 cleanup : non exécuté ; sessions laboratoire et serveur fixture conservés pour suite, aucune fenêtre utilisateur fermée. Premier serveur doublon PID 4592 arrêté après vérification de sa cmdline ; serveur retenu PID 18830 loopback port 51592.
- Aucune lecture/export cookies/storage/historique/credentials, aucune automation sur profil quotidien.

## Besoin ultérieur, hors test courant

Deuxième point d'entrée souhaité : Pi comme AgentProvider dans le panneau Panerelay, distinct du pilotage terminal. Catalogue 0.11.1 fermé codex/claude/qoder/opencode ; SDK/RPC Pi ne prouve pas ACP natif. À cadrer après test terminal : conversations séparées, accès aux mêmes onglets selon autorisations, pas de compatibilité native revendiquée et aucune saisie dans le chat Codex.

#829 reste ouverte ; aucune certification complète ni décision de groupage visuel. #801 et T12–T18 restent hold.
