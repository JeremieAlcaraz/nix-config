# Consommateurs MimiRemind

Ce document certifie la frontière Infra des consommateurs MimiRemind. L’identité durable est le service ou client ; le host n’est qu’une donnée de déploiement et peut changer sans réécrire l’historique des rappels.

## Classification actuelle

| Identité | Host actuel | Type | Autorité attendue | État |
|---|---|---|---|---|
| `pi-local` | `marigold` | extension Pi locale | `create_reminder`, `list_reminders`, `cancel_reminder` | configuré par l’extension globale |
| `pi-worker` | `aster` | runtime Pi distant | mêmes trois outils, token durable hors Git | déclaré et vérifié par les scripts Aster |
| `mimirelation` | `jasmine` | relais applicatif durable | API serveur uniquement, jamais dans le navigateur | supervisé par `mimirelation.service` et Process Compose |

Aucun profil Pi Telegram isolé n’est actuellement déployé. Tout futur profil est donc refusé/non configuré par défaut. Un profil qui doit gérer des rappels doit déclarer simultanément :

- un `mimiremindSource` stable propre au service ou produit ;
- `create_reminder`, `list_reminders` et `cancel_reminder` dans sa liste stricte `tools` ;
- aucun accès `bash`.

Le validateur de `pi-telegram-channel` rejette une autorisation partielle, une attribution absente ou un profil rappel qui accorde `bash`.

## Chemins d’exécution

### Aster

`hosts/aster/scripts/sync-pi-runtime.sh` copie le runtime sélectionné depuis `~/code/agents`, exige exactement un `extensions/mimiremind/index.ts`, refuse l’ancien dossier `extensions/reminderd` et exclut les `.env`, sessions, caches et secrets. Le dry-run ne modifie pas Aster.

Les tâches lancées par `hosts/aster/scripts/pi-task-run.sh` chargent les secrets généraux depuis `/etc/pi-worker/worker.env` et le credential MimiRemind dédié depuis `/etc/pi-worker/mimiremind.env`, sans les afficher, puis imposent :

```text
MIMIREMIND_URL=https://host.tailnet.example
MIMIREMIND_SOURCE=pi-worker
```

Le credential dédié s’installe sans afficher sa valeur avec `hosts/aster/scripts/install-mimiremind-credential.sh`.

### Jasmine et MimiRelation

`mimirelation.service` charge `/etc/mimirelation/mimiremind.env` côté serveur. Le fichier doit appartenir à `root:root`, être en mode `0600` et utiliser le service stable :

```text
MIMIREMIND_URL=https://host.tailnet.example
```

Process Compose supervise le relais sur `127.0.0.1:8181`. Le navigateur passe uniquement par `/reminder-api`, relayé en same-origin par Vite ; il ne reçoit ni le token ni l’URL MimiRemind directe.

L’attribution `source=mimirelation`, l’idempotence de l’outbox et la trace croisée entre les deux applications relèvent de [MimiRelation #93](https://host.tailnet.example/jeremiealcaraz/mimirelation/issues/93).

## Validation

Validation hors ligne :

```bash
just mimiremind-consumers-test
```

Validation live, entièrement en lecture seule :

```bash
just mimiremind-consumers-live-check
```

Elle vérifie le dry-run Aster, les checks Aster et Jasmine, l’accès autorisé depuis Aster/Jasmine et le refus depuis Anemone.

## Dépendances bloquantes connues

La certification complète ne peut pas être déclarée tant que :

1. Infra #769 n’a pas retiré la règle Tailscale historique `* -> *:*` ; cette règle permet encore à Anemone d’atteindre `svc:mimiremind` malgré la grant restreinte.
2. MimiRelation #93 n’a pas certifié l’attribution, l’idempotence et le test bout en bout contrôlé.
3. MimiRemind #6 n’affiche pas encore l’identité du consommateur et son host actuel dans le dashboard.

Ces dépendances sont volontairement séparées : cette tâche ne modifie ni la policy Tailscale live, ni les données PocketBase, ni le dashboard MimiRemind.
