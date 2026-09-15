# Onboarding gardé d’un consumer MimiRemind

Ce workflow assemble le registre déclaratif Infra, la policy Tailscale, les credentials scoped du daemon et `mimiremindctl` sans créer une nouvelle API métier. Il reste strictement séquentiel : chaque mutation dispose de sa propre confirmation.

## Frontières

- `new`, `plan` et `list` n’accèdent à aucun système live.
- Le manifeste et `ops/tailscale/services.json` doivent être relus, commités et poussés avant tout plan applicable.
- Un plan ne contient aucun secret, mais il est créé hors du dépôt en mode `0600`.
- Un plan est lié au commit Git et aux SHA-256 du manifeste, du registre et de la déclaration Tailscale. Tout changement le rend périmé.
- L’émission, la livraison, l’ACL, le registre, le smoke contrôlé et la révocation sont des approbations séparées.
- Les notifications réelles ne font jamais partie de ce workflow.

## Prérequis du host consumer

Le host doit :

- être un inventaire v1 actif ;
- être joignable avec `tailscale ssh root@<host>` ;
- disposer de `mimiremindctl` dans le `PATH` pour la phase `check` ;
- conserver le credential dans un chemin absolu sous `/etc`, appartenant à `root:root` et en mode `0600`.

Le service utilise toujours `https://host.tailnet.example`, identité stable de `svc:mimiremind:443`. Une adresse Calendula brute est interdite.

## 1. Préparer le manifeste

`new` imprime seulement un template YAML. La redirection est un choix explicite de l’opérateur :

```bash
just mimiremind-consumer-new \
  example-api 'Example API' example-host \
  'application relay' production typescript \
  > /tmp/example-api.yaml
```

Relire le résultat, puis l’ajouter volontairement sous :

```text
ops/mimiremind/consumers/manifests/example-api.yaml
```

Générer et vérifier le registre :

```bash
just mimiremind-consumer-registry-render
just mimiremind-consumer-registry-check
```

Ajouter l’adresse Tailscale du host à `accessSources` du service `mimiremind` dans `ops/tailscale/services.json`. Cette déclaration n’applique pas la policy live.

Valider, commiter et pousser ces changements avant de poursuivre.

## 2. Produire le plan

```bash
install -d -m 0700 ~/.local/state/mimiremind-consumers/plans

just mimiremind-consumer-plan \
  example-api \
  192.0.2.20 \
  /etc/example-api/mimiremind.env \
  ~/.local/state/mimiremind-consumers/plans/example-api.json
```

Le résumé affiche le hash et toutes les confirmations exactes. `plan` refuse notamment :

- un manifeste ou registre invalide ;
- des déclarations non commitées ;
- une source Tailscale absente de la déclaration du service ;
- une destination hors de `/etc` ;
- un plan écrit dans le dépôt Git ;
- l’installation automatisée d’un credential sur le poste local Marigold.

## 3. Appliquer, une phase à la fois

Remplacer `<hash>` par la valeur relue dans le résumé.

### Émission du credential

```bash
just mimiremind-consumer-apply \
  ~/.local/state/mimiremind-consumers/plans/example-api.json \
  credential-issue \
  credential-issue:<hash>
```

Le daemon écrit le secret une fois dans `/run/mimiremind-credentials` sur Calendula. Le fichier est root-owned `0600`. Seuls le key ID et les metadata redacted sont enregistrés localement.

### Livraison

```bash
just mimiremind-consumer-apply \
  ~/.local/state/mimiremind-consumers/plans/example-api.json \
  credential-deliver \
  credential-deliver:<hash>
```

Le secret est streamé directement de Calendula vers le host, sans argument, stdout, fichier local ou log. La destination est installée atomiquement en `root:root:0600`, puis la source éphémère est supprimée.

Si le transfert ou sa vérification échoue, la destination partielle est supprimée, le credential émis est révoqué et la source éphémère est effacée.

L’activation ou le redémarrage du service applicatif reste une opération propre au host et une approbation séparée : le workflow n’exécute aucune commande applicative arbitraire.

### Registre dashboard

```bash
just mimiremind-consumer-apply \
  ~/.local/state/mimiremind-consumers/plans/example-api.json \
  registry \
  registry:<hash>
```

Cette phase délègue au rollout atomique Calendula et utilise le hash du registre inclus dans le plan. Elle ne rebuild pas MimiRemind.

### Policy Tailscale

```bash
just mimiremind-consumer-apply \
  ~/.local/state/mimiremind-consumers/plans/example-api.json \
  tailscale \
  tailscale:<hash>
```

Cette phase passe exclusivement par `scripts/tailscale/ts-policy-sync.py --apply --service mimiremind`. Elle intervient en dernier : si l’application atomique de la policy échoue, le registre précédent est restauré, le credential est révoqué et sa copie sur le host est supprimée.

Les phases doivent être exécutées dans cet ordre : émission, livraison, registre, Tailscale, puis check. L’état local non secret est conservé sous `~/.local/state/mimiremind-consumers/<consumer>.json` en mode `0600`.

## 4. Certifier sans livraison réelle

Après activation explicite du service applicatif :

```bash
just mimiremind-consumer-check \
  ~/.local/state/mimiremind-consumers/plans/example-api.json \
  check:<hash>
```

Le check distant utilise le credential root-owned avec `mimiremindctl consumer check`. Il crée un rappel à 24 heures, vérifie le replay idempotent, la source imposée par le serveur et la liste privée, puis annule le rappel. En cas d’erreur, `mimiremindctl` tente également le nettoyage.

## 5. Révoquer

```bash
just mimiremind-consumer-revoke \
  ~/.local/state/mimiremind-consumers/plans/example-api.json \
  revoke:<hash>
```

La révocation intervient d’abord dans MimiRemind. Le fichier livré est ensuite supprimé du host. Le key ID, ses metadata et les rappels historiques restent présents ; seule l’autorité disparaît.

## Lister

```bash
just mimiremind-consumer-list
just mimiremind-consumer-list json
```

Cette commande lit uniquement le registre versionné et ne contacte aucun host.

## Tests offline

```bash
just mimiremind-consumer-workflow-test
just mimiremind-consumers-test
just ts-policy-test
```

Les fixtures remplacent SSH, Tailscale, Calendula et le host consumer. Elles vérifient les plans déterministes, les confirmations, l’ordre strict, la non-divulgation des secrets et les rollbacks de livraison avant toute certification avec un projet réel.
