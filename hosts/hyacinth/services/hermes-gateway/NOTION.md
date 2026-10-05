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

## Source et import

Skill live `productivity/notion` 2.0.0, fallback REST/curl ; aucune installation de
`ntn` ou mise à jour de skills nécessaire pour injecter le credential.

Source SOPS canonique : `secrets/hermes-gateway.yaml`, champ `notion.api_token`.
Un seul consommateur déclaré ici : Hyacinth. La clé existante de production est
réutilisée sans rotation/révocation ; si d'autres hosts la déclarent ultérieurement,
centraliser la valeur sous `secrets/common.yaml` avant de la dupliquer.

Import opérateur one-shot : `hosts/hyacinth/scripts/import-notion-secret.py`,
**uniquement dans la session tmux dédiée 1Password** `op-notion-844`, après accord
sur l'accès ciblé. Compte `my.1password.eu`, coffre `Personal`, item
`notion-prod-interne-api-token` (ID stable déclaré dans le script), champ exact
`credential` de type concealed, confirmé par métadonnées. Aucune valeur affichée.
Le script refuse un remplacement par une autre clé sans décision de rotation.
1Password n'est pas une dépendance au démarrage : les déploiements utilisent SOPS.

## Commandes ciblées

```sh
just hyacinth-notion-secrets dry-run
just hyacinth-notion-secrets check
just hyacinth-notion-secrets apply hyacinth
```

- `dry-run` : aucune connexion, décryption, écriture ou restart.
- `check` : lecture seule ; ne retourne que présence des clés, PID et égalité
  file/process, jamais une valeur ou un hash du secret.
- `apply hyacinth` : staging privé SOPS nettoyé à la sortie, worker non secret dans
  `/root/.local/state/hermes-notion-844/operator`, transfert du token via stdin,
  convergence atomique 0600 de deux alias de la même clé : `NOTION_API_KEY` et
  `NOTION_API_TOKEN`. Aucune interpolation shell entre ces clés.

Le worker préserve les autres lignes `.env` et refuse les valeurs quotées ambiguës
ou multilignes au lieu de risquer une altération. Erreurs de parsing/secret
supprimées des sorties. Ni build, ni changement de source/auth/config/skills,
ni restart. Ne pas passer le token en argument, variable shell ou commentaire.

## Protection contre la sync et retour arrière

L'apply et l'extraction de runtime par `sync-runtime.sh` prennent le même verrou
`/run/lock/hermes-runtime-sync.lock`. Le marqueur runtime `.notion-managed` fait
**refuser toute sync générale** ; `--source-only` demeure possible. Ce blocage
conservateur protège aussi contre une configuration macOS périmée. Une convergence
runtime complète future doit être traitée explicitement, pas contourner le marqueur.

La dernière `.env` précédant un changement est conservée dans
`.env.notion-previous`, mode 0600, pour un rollback opérateur. Elle peut contenir
les autres secrets : ne jamais l'afficher/exporter. Ne pas supprimer le marqueur
pour forcer une sync. Restic protège le runtime ; SOPS est la source de restauration
de la clé. La rotation doit coordonner les autres consommateurs de production.

## Activation et preuve réelle

`apply` ne change pas l'environnement du gateway déjà lancé. `check` différencie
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

Faux tokens uniquement : preservation des autres clés, doublons/export, refus
multiligne/symlink/token invalide, idempotence, atomicité, nettoyage et mode 0600,
dry-run sans SSH/SOPS et import refusé hors tmux. Pas de suite générale ni Nix local.
