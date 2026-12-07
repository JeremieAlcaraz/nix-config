# Clover par profil Pi et Hermes — infra#920

## État et périmètre

Le socle Pi reste indépendant de Clover. Déclarer le fournisseur est une décision par profil, pas par machine ni par package. Un profil absent de la déclaration ne reçoit ni configuration ni clé. Deux pilotes et sept profils existants sont raccordés au même parcours, avec une vérification distincte par profil. Aucun runtime existant n'a été reconfiguré ni redémarré. Le Pi éventuel du service `cal-worker` n'est pas le profil interactif de Primrose.

## Inventaire et état d'adoption

| ID `clover-profile` | Compte et profil | Sélection et stratégie de reconstruction |
| --- | --- | --- |
| `primrose-pi` | `root`, Pi `cal-worker-dev` | Clover GPT‑6.1 Terra ; clé dédiée hors checkout et champs Clover manquants restaurables |
| `hyacinth-hermes` | `root`, Hermes | GPT‑6 Luna, Claude Haiku 5.5, GPT‑5.6 Luna, routes auxiliaires ; injection ciblée `.env` après restauration du routage |
| `aster-worker` | `root`, Pi worker | Magpie `codex/gpt-6.1-terra` reste le défaut ; Clover GPT‑6 Luna est une option séparée avec réinjection de sa clé si absente |
| `jasmine-dev` | `root`, Pi `mimirelation-dev` | Clover GPT‑6 Luna ; clé dédiée `/etc/mimirelation-dev/clover.key`, réinjectée si absente sans dépendre du chat |
| `anemone-telegram` | `pi-telegram-channel`, MimiFit | Clover GPT‑5.6 Luna ; propriétaire opérationnel de la clé commune et vérification de Telegram et Web avant application |
| `anemone-web` | `mimifit-pi-web`, MimiFit | Clover GPT‑5.6 Luna ; même source via `LoadCredential`, vérification indépendante, aucune écriture depuis le profil Web |
| `buttercup-mimibook` | `mimibook`, MimiBook | Clover GPT‑5.6 Luna ; garde les huit entrées du catalogue observé et réinjecte la clé dédiée si absente |
| `heather-mimihome` | `mimihome`, MimiHome | Clover GPT‑5.6 Luna ; réinjecte la clé privée source utilisée par `LoadCredential` si absente |
| `jonquil-mimijob` | `mimijob`, MimiJob | Clover GPT‑5.6 Luna ; réinjecte la clé privée source utilisée par `LoadCredential` si absente |
| Hors périmètre : Aster / pilote TUIOS historique | `pi-dev-pilot` | GPT‑6 Luna ; profil d'essai avec `models.json` lié et propriétaire de `settings.json` hors contrat ; pas de normalisation implicite |
| Hors périmètre : Jasmine / MimiRelation applicatif | chat #99 | Consommateur Clover non-Pi/Hermes ; sa clé et sa procédure de récupération ne sont pas modifiées |

Pour les profils historiques, restaurer d'abord les profils et unités natifs, puis exécuter `clover-profile`. Ce dernier ne réécrit aucun modèle, catalogue ni choix utilisateur. Exception strictement bornée : sur Jasmine, le plan peut détecter l'ancien pointeur de développement. L'apply installe d'abord la clé dédiée, puis remplace uniquement le pointeur dans les champs gérés des deux fichiers actifs (`profile/models.json`, `pilot.json`). Un autre pointeur est une dérive et fait refuser la procédure. Le chat conserve son fichier de production. Les deux fichiers portent actuellement la même valeur Clover : c'est une séparation du stockage et de la restauration, pas une rotation ni une isolation des droits côté fournisseur.

## Amorçage et garde-fous

Amorçage contrôleur vérifié le 2026-11-25 après révocation par le propriétaire du premier compte orphelin. Le nouveau compte `infra-clover-controller` est utilisable depuis Marigold sans authentification Desktop pour l'appel API de vérification : identité de service confirmée, `agents` accessible, `Personal` refusé. Le jeton d'exécution est dans le Trousseau (`infra-clover-controller`, compte `op-service-account`), avec une copie de secours vérifiée dans `Personal` (`infra-clover-controller-token`). Le 2026-12-07 (infra#937), ce compte est devenu le compte de service générique `agents` : jeton dans le Trousseau (service `op-service-account`, compte `agents`), copie de secours renommée `agents-service-account-token`, même jeton et même périmètre. Le test d'amorçage n'a modifié aucun item dans `agents`. L'item `clover-api-key` a ensuite été déplacé de `Personal` vers `agents` : l'ancien ID n'est plus accessible dans `Personal`, la valeur dans le nouveau coffre est identique, la référence est lisible par le compte de service et le catalogue Clover répond avec cette clé. Les références actives d'infra, dont le manifeste `.env` Hermes de Hyacinth, pointent vers `agents`. Aucun secret runtime ni service n'a été modifié lors du déplacement.

1. Réutiliser le coffre existant `agents`. Décision propriétaire : un seul compte de service pour le contrôleur, `read_items,write_items` sur ce coffre et aucun accès à `Personal`, droit de partage ou droit de création de coffres. Ce périmètre vaut pour tous les items d'`agents` ; malgré la capacité d'écriture, la convergence Clover n'effectue que la lecture de l'item exact. Le jeton reste sur le contrôleur, hors Git, workspaces et cibles. Aucun fallback Desktop automatique sur erreur.
2. Préparer la migration de l'item unique `clover-api-key` (champ `credential`) et le retour arrière avant changement de référence. La valeur Clover ne change pas ; aucune copie parallèle permanente. Recenser, mettre à jour et vérifier les références de reconvergence/restauration, pas seulement les fichiers de clés déjà rendus.
3. Le plan et le check n'utilisent jamais le jeton du compte de service. Un apply approuvé résout uniquement `op://agents/clover-api-key/credential` sur le contrôleur. Ne jamais sérialiser la clé dans un plan, un reçu, des arguments, des logs ou des sauvegardes du workspace. L'envoi vers la cible se fait via le transport authentifié, séparément des métadonnées déclaratives.
4. La fonction d'installation exige un répertoire privé déjà validé, un verrou par profil et l'identité runtime. Une clé absente peut être installée, la même clé est un no-op, une clé différente est un conflit. Cette story n'autorise pas de rotation implicite.
5. Les adaptateurs Pi et Hermes réconcilient seulement les champs déclarés ; aucun remplacement global de profil. Distinguer « configuration sur disque prête » et « session/service déjà lancé utilise cette configuration ». Les pilotes utilisent un prompt fictif, jamais de transcriptions ni de données métier. Un changement de service, une activation ou une adoption sur un autre profil requiert son propre plan observé.

## Procédure pilote depuis Marigold

Dans un tmux contrôleur avec accès au Trousseau, sélectionner **un** profil de la matrice :

```sh
just clover-profile plan primrose-pi
just clover-profile apply primrose-pi --plan-sha256 <empreinte-du-plan>
just clover-profile check primrose-pi
```

Le plan lie les sources et l'état des champs gérés. `apply` relit le plan, résout la clé depuis le compte de service et vérifie le modèle déclaré et les fallbacks dans le catalogue Clover avant tout envoi à la cible. Le jeton n'est jamais transféré. `check` n'ouvre pas le Trousseau : il ne vérifie que la configuration et la présence du secret. L'égalité avec le coffre est vérifiée par `apply`. Si le résultat d'un apply est perdu, relire l'état avant toute nouvelle décision. Il n'y a ni redémarrage, ni rotation, ni rejeu automatique.

- **Primrose** : le runtime Pi et les répertoires privés doivent d'abord exister. Le contrôleur installe la clé hors checkout et les seuls champs Pi gérés s'ils manquent. Il refuse les réglages Clover divergents plutôt que de les écraser. Les autres providers et réglages restent en place. Recréer un profil de base avec le parcours workspace habituel, puis appliquer ce plan : ne jamais restaurer la clé depuis un snapshot du workspace.
- **Hyacinth** : restaurer ou installer le socle Hermes et le routage via le parcours Hyacinth habituel. Ce contrôleur vérifie le routage natif et peut réinjecter uniquement `CLOVER_API_KEY` dans `.env` ; il ne restaure pas les autres accès `Personal`. Si les routes divergent, il refuse et laisse le parcours de modèles Hermes indépendant. Aucun autre secret ni réglage n'est remplacé.
- **Jasmine** : `just clover-profile plan jasmine-dev`, puis `apply` avec son empreinte et `check`. Un profil déjà rétabli mais sans clé est réapprovisionné depuis `agents`, sans lecture du fichier de production. Le répertoire dédié est créé `root:root 0700` si nécessaire, et le fichier `root:root 0600` est hors sauvegarde du workspace. Après une interruption, relire plan/check : les deux pointeurs sont atomiques chacun, et un état partiellement migré reste explicitement reconnu. Les nouvelles sessions Pi utilisent le nouveau pointeur ; les sessions existantes ne sont pas relancées.
- **Anemone** : `just clover-profile plan anemone-telegram` vérifie les deux profils et le `LoadCredential` de Web. Appliquer l'empreinte de ce plan, puis vérifier `anemone-telegram` et `anemone-web`. L'ancien script `hosts/anemone/scripts/configure-pi-telegram-clover.sh` délègue au même parcours et ne lit plus la clé sur l'hôte Clover. Si la clé a été réinjectée pendant que Web tourne, systemd ne recharge pas les credentials de son processus à chaud : une activation du service, si nécessaire, reste une opération séparée.
- **Retour arrière** : sur les pilotes existants, égalité vérifiée et aucun fichier de configuration/secret modifié, donc aucun retour arrière runtime requis. Pour une future reconstruction, ne retirer que les entrées ajoutées pendant l'opération, après confirmation de l'état et de l'absence de consommateurs. Ne pas restaurer un `.env` complet à l'aveugle. Revenir sur la migration du coffre est une opération séparée : revenir simultanément sur les références actives, déplacer l'item unique, vérifier son identité et le catalogue, puis suspendre ce contrôleur jusqu'à reprovisionnement de ses droits. Ne pas dupliquer ni faire tourner la clé implicitement.

## Vérifications pilotes

Deux plans et applications réelles par profil ont confirmé que la clé installée correspond à la clé source, sans modification des fichiers de configuration ou de secrets. `check` conforme sur les deux cibles. Pi sur Primrose a répondu au prompt fictif avec GPT-6.1 Terra. Pour Hermes, le résolveur natif a été exercé avec une projection des routes déclarées et trois prompts fictifs ont réussi via Clover (GPT-6 Luna, Claude Haiku 5.5 et GPT-5.6 Luna), sans tester depuis une conversation ou un canal du gateway. Les routes auxiliaires ont été vérifiées contre la déclaration. Les identifiants d'invocation de `cal-worker` et `hermes-gateway` sont restés identiques. Les chemins d'installation sur profil neuf et de refus de dérive sont couverts par tests synthétiques ; aucun profil live n'a été cassé ou vidé pour simuler une restauration.

Pour les sept profils historiques raccordés, un plan, un apply et un check distincts ont confirmé les sélections observées et l'identité de la clé avec la source. Les sept apply ont été des no-op. Les unités MimiRelation, Pi Telegram, MimiFit Web, MimiBook, MimiHome et MimiJob ont été revérifiées actives. Les tests de réinjection utilisent des données fictives ; aucune clé live n'a été supprimée pour simuler une récupération.

Séparation Jasmine vérifiée ensuite sur un répertoire de clé initialement absent : apply réussi, prompt fictif dans une nouvelle session Pi avec GPT-6 Luna, puis apply sans changement. L'application du contrat partagé Anemone a vérifié les deux consommateurs sans réécrire leur clé. Les métadonnées des fichiers de production Jasmine et Anemone et les identifiants d'invocation des trois services sont restés identiques.
