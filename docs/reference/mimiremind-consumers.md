# Consommateurs MimiRemind

Infra possède l’état désiré non secret des consommateurs MimiRemind. L’identité durable est le service ou client ; le host n’est qu’une donnée de déploiement mutable et peut changer sans réécrire l’historique des rappels.

## Source de vérité

Chaque consommateur dispose d’un manifeste sous `ops/mimiremind/consumers/manifests/`, validé par le contrat `ops/mimiremind/consumers/v1.schema.json`.

| Identité | Host actuel | Type | SDK | Scopes |
|---|---|---|---|---|
| `pi-local` | `marigold` | Pi extension | `pi-extension` | create, list-own, cancel-own |
| `pi-worker` | `aster` | remote Pi runtime | `pi-extension` | create, list-own, cancel-own |
| `mimirelation` | `jasmine` | application relay | `typescript` | create, list-own, cancel-own |
| `mimiflow` | `clematis` | application relay | `go` | create |

Un manifeste contient uniquement :

- `api_version` ;
- l’`id` stable du consumer ;
- son nom d’affichage ;
- son host courant ;
- son type, son environnement et son SDK ;
- ses scopes MimiRemind.

Les tokens, chemins de credentials et autres secrets sont interdits. Les credentials restent dans les fichiers runtime root-owned prévus pour chaque consumer.

## Identité stable et placement mutable

L’`id` n’est jamais le nom du host. Par exemple, déplacer `mimirelation` de Jasmine vers un autre host modifie seulement `host`; les rappels historiques restent attribués à `mimirelation`.

Le validateur exige que le host référencé soit un inventaire v1 actif dans `hosts/<host>/inventory.yaml`. Le placement déclaré n’accorde aucun accès réseau et n’émet aucun credential.

## Registre généré

Le générateur produit `ops/mimiremind/generated/consumers.json` dans le format runtime du daemon. Les manifestes sont triés par ID et seuls les champs nécessaires au dashboard sont publiés ; `sdk` et `scopes` restent dans l’état désiré Infra.

```bash
just mimiremind-consumer-registry-validate
just mimiremind-consumer-registry-render
just mimiremind-consumer-registry-check
```

Le fichier généré est versionné pour rendre chaque changement relisible. `check` échoue s’il ne correspond plus aux manifestes et fait partie des guardrails offline.

L’onboarding et la révocation gardés sont documentés dans [MIMIREMIND-CONSUMER-ONBOARDING.md](../guides/mimiremind-consumer-onboarding.md). Ils utilisent des plans liés au commit et des approbations séparées pour Tailscale, l’émission, la livraison, le registre, le smoke et la révocation.

## Publication sur Calendula

Le registre runtime est installé à l’emplacement stable :

```text
/etc/mimiremind/consumers.json
```

MimiRemind le lit via :

```text
MIMIREMIND_CONSUMERS_FILE=/etc/mimiremind/consumers.json
```

La publication se fait séparément des manifestes, avec un plan sans SSH, un hash exact d’approbation, une installation atomique et un rollback. Elle ne modifie ni le binaire `/opt/reminderd/reminderd`, ni SQLite, ni Tailscale, ni les credentials.

La première activation de la variable d’environnement nécessite un redémarrage contrôlé de `reminderd.service`. Ensuite, le dashboard relit le fichier à chaque requête : un changement de registre apparaît sans rebuild et sans redémarrage du daemon.

## Chemins d’exécution existants

### Aster

`hosts/aster/scripts/pi-task-run.sh` charge le credential dédié depuis `/etc/pi-worker/mimiremind.env` et impose l’URL stable. Le consumer est `pi-worker`, indépendamment du host Aster.

### Jasmine et MimiRelation

`mimirelation.service` charge `/etc/mimirelation/mimiremind.env` côté serveur. Le navigateur passe uniquement par `/reminder-api` et ne reçoit jamais le token. Le consumer est `mimirelation`, indépendamment du host Jasmine.

### Pi local

L’extension Pi locale utilise le consumer stable `pi-local`. Son placement courant est Marigold et reste une métadonnée non historique.

Aucun profil Pi Telegram isolé n’est actuellement déployé. Tout futur profil reste refusé par défaut tant qu’il n’a pas son propre consumer et son propre credential, les trois outils rappel ensemble et aucun accès `bash`.

## Validation

Validation hors ligne :

```bash
just mimiremind-consumers-test
just mimiremind-consumer-registry-check
just inventory-guardrails-quick
```

Validation live, en lecture seule :

```bash
just mimiremind-consumers-live-check
```

Après publication, le check Calendula vérifie également que le fichier runtime correspond au registre versionné et que le dashboard expose les consumers attendus sans modifier de rappel.
