# Notion pour Hermes sur Hyacinth — #844

Issue : https://host.tailnet.example/jeremiealcaraz/infra/issues/844

## Activation validée — 5 octobre 2026

Commit d'implémentation `04974a7b`. Import SOPS puis apply ciblé terminés sans
exposition du secret. Après accord séparé dans le formulaire : ancien PID 118740,
zéro agent actif, planned-stop puis démarrage **PID 119889**, toujours Hermes
0.21.5, Telegram connecté et auto-prune false.

`check` : clés présentes dans fichier et processus, alias égaux, correspondance
file/process vraie. Test via le vrai `terminal_tool` de Hermes, lancé avec
l'environnement du gateway : deux clés disponibles dans le terminal, exit 0 ;
uniquement des booléens retournés. Pas de requête LLM ni de modification de skill.

API Notion avec les credentials du gateway, version explicite `2025-09-03` :
`GET /v1/users/me` **200** ; base explicitement fournie par l'utilisateur :
`GET /v1/databases/<id>` **200**, une data source, query en lecture seule limitée
à une ligne **200**. Seuls codes/types/comptages affichés, aucun titre/contenu.
L'endpoint page retournait 400 car la ressource est une base ; test corrigé vers
l'endpoint database, sans modifier les permissions. Aucune écriture Notion.

Tests offline : **12 Notion + 7 sync PASS**, ShellCheck et diff-check PASS.
Le verrou Git vide/ancien empêchant le commit a été archivé, sans suppression,
uniquement après accord explicite et recontrôle d'âge/absence de détenteur.
Les commits restent locaux : pas de push global embarquant le travail concurrent.

## Source unique : 1Password (infra#902, 17 novembre 2026)

Skill live `productivity/notion` 2.0.0, fallback REST/curl ; aucune installation de
`ntn` ou mise à jour de skills nécessaire pour injecter le credential.

La seule source de la clé est l'item 1Password `notion-prod-interne-api-token`
(coffre `Personal`, champ `credential`). `hosts/hyacinth/services/hermes-gateway/hermes-env-secrets.json`
la relie aux deux alias `NOTION_API_KEY` et `NOTION_API_TOKEN` ; `just hyacinth-env-secrets`
(aperçu puis `apply`) met le `.env` à jour depuis la session tmux 1Password, sans restart.

L'ancienne copie SOPS (`notion.api_token`), l'import `import-notion-secret.py` et
l'apply SOPS de `notion-secrets.sh` ont été retirés : même valeur vérifiée par empreinte
avant retrait. Les commits antérieurs à cette date gardent l'historique #844.

```sh
just hyacinth-notion-check
```

Lecture seule : présence des clés dans le fichier et dans le processus du gateway,
alias égaux et `file_process_match`. Jamais une valeur ou un hash du secret.

Le marqueur runtime `.notion-managed` et `.env.notion-previous` (0600, peut contenir
d'autres secrets : ne jamais l'afficher) restent sur Hyacinth ; `sync-runtime.sh`
continue de refuser une sync générale tant que le marqueur existe. La rotation doit
coordonner les autres consommateurs de cette clé partagée.

## Activation et preuve réelle

`just hyacinth-env-secrets apply` ne change pas l'environnement du gateway déjà lancé. `check` différencie
clés présentes dans le fichier et clés réellement actives dans le processus.
Un restart n'est autorisé qu'après **accord séparé**, fenêtre d'interruption
Telegram et absence d'agent actif. Utiliser le protocole planned-stop validé pendant
#842, pas un SIGTERM brut ni l'apply général qui met aussi à jour les dépendances.

Après activation, vérifier `file_process_match=true`, puis `GET /v1/users/me` et
lecture d'une page explicitement autorisée. Rapports HTTP/présence uniquement,
pas de contenu utilisateur ni de valeur de clé. Pas d'écriture Notion pendant les
tests. Une clé valide ne donne accès qu'au périmètre autorisé de sa connexion.

Le skill annonce une version API `2025-09-03` ; les docs actuelles utilisent
`2026-03-11`. Valider explicitement la version du test avant de changer un contrat
API ; injection de secret et changement de version sont distincts.

## Tests offline

```sh
python3 tests/inventory/test-hyacinth-notion.py
python3 tests/inventory/test-hyacinth-sync-runtime.py
shellcheck hosts/hyacinth/scripts/notion-secrets.sh hosts/hyacinth/scripts/sync-runtime.sh
```

Source unique 1Password déclarée, aucun apply ni SOPS dans la vérification Notion.
