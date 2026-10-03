# #829 — Panerelay standard en laboratoire isolé

## État de reprise après rapatriement dans main

Le worktree expérimental est retiré après conservation des preuves. Le [rapport live partiel](LAB-RESULTS.md) confirme URL/snapshot/saisie/clic sur Lab A via Panerelay 0.11.1 et Agent Browser 0.38.1. Ce dossier est un dossier de certification historique, pas le domicile d’une implémentation Panerelay. #829 reste ouverte/en attente : focus, multi-onglets/sessions, révocation et Canary restent non certifiés. Les anciens blocages mode local/consentement ci-dessous décrivent la préparation passée, pas le dernier résultat. Reprendre dans le dépôt propriétaire de l’intégration si du code produit est nécessaire.

## Décision actuelle — prioritaire sur l'ancien cadrage

L'utilisateur abandonne l'adaptateur à capacités fermées comme cible de ce POC. Tester **Panerelay standard avec ses capacités complètes** en laboratoire isolé : absence de grant, current-tab puis all-tabs autorisé par l'humain, ciblage de deux onglets et d'un tiers, création inactive, focus OS/onglet visible, multi-sessions, révocation/reconnexion et fermeture du seul onglet agent. Multi-browser Chromium/Canary uniquement sur profils jetables si possible.

Si succès et revue : envisager un **groupage visuel**, inspiré de pi-chrome, des nouveaux onglets agent seulement. Le groupe n'est PAS une frontière de sécurité ; aucun déplacement d'onglet humain sans demande. Aucun développement supplémentaire de `group-gate.mjs` pour cette cible.

**État actuel : #829 ouverte/blocked sur passage humain au mode local puis consentement laboratoire.** Le choix architecture est résolu. Cette session reste remote/scraping ; aucun appel remote ne sera utilisé pour tester le local. Client/provider effectivement callable à vérifier via `agent_browser` ; aucun contournement bash/Playwright/CDP ni modification automatique du mode/profil.

**Restrictions maintenues :** pas de lecture/export cookies/storage/historique/credentials via CDP, même si le produit le permet. Aucun profil quotidien sans accord distinct et sauvegardes fraîches vérifiées ; aucun lancement sur user-data-dir canonique. Pas de fermeture de fenêtre utilisateur, d'update globale silencieuse, de push/merge/clôture sans revue. #801 et T12–T18 restent hold.

Exécution : [LAB-PROTOCOL.md](LAB-PROTOCOL.md), matrice L01–L14 entièrement **NOT RUN**. Les tests historiques offline ne remplacent aucune de ces preuves live. Le Native Host préexistant n'a pas été modifié par ce recadrage.

## Historique immuable de l'étape stricte — ne plus suivre comme plan d'exécution

Les constats et 40 tests ci-dessous sont conservés. Le NO-GO était conditionnel aux exigences strictes précédentes, abandonnées comme cible de ce POC ; il ne constitue pas un veto à l'essai standard. Le contrat original complet reste dans `_factory/epic-shared-browser-automation-platform/poc-authorized-tab-group.strict-history.md`, identique au commit `73a77608`. Le contrat actuel conserve le chemin `poc-authorized-tab-group.md` pour les liens existants.

### Ancien verdict intermédiaire

**NO-GO pour installer Panerelay 0.11.1 inchangé comme frontière groupe/confidentialité.**
Ce verdict ne porte NI sur la faisabilité du groupe, NI sur celle d'un adaptateur à capacités fermées.
**#829 reste ouverte, en `status/blocked` sur décision d'architecture ; le POC fonctionnel n'est pas terminé.** Les 40 tests offline ont également été relancés avec succès par la supervision indépendante. Ce dossier ne contient aucune extension installable ni patch d'intégration. L'umbrella #801 et T12–T18 restent en hold.

Livrable de cette étape : un audit reproductible de la politique upstream et un modèle exécutable des invariants d'admission/révocation. Aucun test live, aucune installation, aucun changement de mode/profil, aucun consentement automatisé dans cette session.

## Reproduire

Prérequis : Git et Node >=22.18 (testé avec Node 26.7). Aucune dépendance npm.
Depuis ce dossier :

```sh
node prepare-sources.mjs
POC829_PANERELAY="$PWD/.sources/panerelay" node --test *.test.mjs
```

Le script télécharge uniquement les sources publiques à tags exacts, vérifie commits et SHA-256 de fichiers examinés, refuse de remplacer un checkout modifié. `.sources/` reste ignoré. Le verrou contient aussi Agent Browser 0.33.0 (baseline upstream, contrairement à 0.38.1 qui n'hérite pas de sa certification). Les tests appellent la fonction de politique TypeScript upstream réelle ; les expressions synthétiques ne sont **jamais exécutées**.

## Résultats auditables, pas garanties globales

- `browser-relay-policy.ts` laisse passer `Runtime.evaluate`, `Runtime.callFunctionOn`, `Network.getCookies` same-origin, `DOMStorage.getDOMStorageItems`, `Network.getResponseBody` et une méthode inconnue au niveau de cette fonction. Cela ne prouve pas que chaque méthode inconnue réussirait dans Chromium.
- `Browser.close` et cookies globaux y sont refusés.
- `apps/extension/src/background/index.ts:1093–1160` vérifie l'éligibilité de l'onglet puis transmet `message.method/params` à `chrome.debugger.sendCommand`. Pas de filtre fermé des méthodes dans ce chemin.
- `index.ts:1010–1026` requiert all-tabs pour créer ; `active:false` est bien présent. `shared/messages.ts` ne définit que none/single-tab/all-tabs.
- `packages/bridge/src/browser-relay.ts:2085` appelle la politique ; `:2091` intercepte `Page.bringToFront`. Point d'interception utile, pas une preuve live sans focus.
- `packages/bridge/src/host-updater.ts` résout npx pour updater ; le mécanisme est documenté dans `docs/compatibility/native-host-self-update.md`. Versionner l'extension seule n'est pas suffisant.

Sources primaires : fichiers aux commits épinglés dans `sources.lock.json`, `docs/compatibility/agent-browser-0.33.0.md`, `packages/setup/README.md` et `docs/compatibility/native-host-self-update.md` du checkout Panerelay. Aucun résultat upstream n'est présenté comme notre certification locale.

## Pourquoi le patch groupe est possible mais ne règle pas tout

Un patch groupe doit introduire une autorité issue d'un geste utilisateur dans l'extension, propager une identité opaque navigateur/profil/fenêtre/groupe, filtrer la découverte initiale **et** les commandes, surveiller déplacements/suppression/onglets enfants et traiter création puis groupage comme deux opérations distinctes. Les hooks `isTabEligible`, `runCdpCommand`, la création de target et les événements `tabs` sont des points d'insertion concrets. Le bridge doit invalider sessions/réponses/événements sur changement de génération. Un contrôle dans le seul wrapper Pi serait insuffisant.

Un simple ajout `groupId === authorizedGroupId` ne ferme pas les voies cookies/storage/JS. Inversement, bloquer tout Runtime casse certains chemins normaux Agent Browser :

| Agent Browser 0.33.0 | Source exacte | Besoin Runtime |
| --- | --- | --- |
| Snapshot avec sélecteur | `cli/src/native/snapshot.rs:235–252` | `Runtime.evaluate(document.querySelector(...))` |
| Résolution/inspection éléments | `snapshot.rs:469,719,817` | `callFunctionOn` / `evaluate` |
| Fill | `interaction.rs:114–169` | `callFunctionOn` pour focus, sélection, reset, événement input puis `Input.insertText` |

Cela ne démontre PAS que chaque snapshot sans option échoue sans Runtime. Il faut mesurer les chemins requis plutôt que conclure à une incompatibilité absolue.

### Stratégies à arbitrer en revue

1. **Patch groupe + provider CDP inchangé** : minimise le changement mais ne satisfait pas l'interdiction d'export cookies/storage/JS arbitraire. No-go pour le contrat actuel.
2. **Patch groupe + filtrage de scripts Agent Browser exacts** : interception possible dans bridge ET extension, version client figée, arguments structurés et objets/références liés à la bonne génération. Un regex de blacklist ne suffit pas. Matrice compatibilité importante, variations/sous-frames/événements à auditer ; pas impossible, mais pas un simple patch de permission.
3. **Adaptateur à capacités fermées derrière le même outil Pi** : recommandé pour la frontière forte. `snapshot`, `click`, `fill` deviennent des opérations bornées exécutées par code de confiance, pas une entrée CDP arbitraire. Le backend local peut être différent tout en conservant `agent_browser` comme surface. Nécessite une intégration native Pi et des fonctions d'interaction propres ; ce modèle offline n'est pas encore cet adaptateur.

Les snapshots eux-mêmes peuvent contenir des données personnelles affichées. Aucune solution ne garantit l'absence de secrets dans les données visibles tout en promettant une lecture arbitraire du DOM ; préciser la politique de champs sensibles. Un groupe partage sessions/cookies du profil et n'isole pas les effets métier d'un clic.

## Prototype de frontière — portée exacte

`group-gate.mjs` est une machine à états **non raccordée à Chrome/Panerelay**. Les fonctions `grantFromHuman`, `observe`, `remove`, `revoke`, `completeCreation` représentent une autorité de confiance (extension/événements) et ne doivent jamais être exposées comme RPC à l'agent. Elles ne sont pas une implémentation du consentement.

- Identité exacte, génération à chaque grant, révision d'onglet à chaque observation ; tickets opaques à usage unique.
- URL/snapshot ne sont que des intentions ; pas de lecture navigateur réelle. Clic/saisie explicitement refusés car non implémentés.
- Budget privé : nombre maximal d'onglets **admis**, humains et agent, plus réservations. Les ajouts humains priment sur les réservations ; completion revérifie le budget. Un ajout manuel au-delà du budget reste dans Chrome mais n'obtient pas d'autorité. Ce modèle ne limite pas le nombre physique d'onglets que l'humain peut créer.
- Création non atomique : si admission échoue, l'intégration future doit mettre l'onglet créé en quarantaine (non publié, aucune commande), puis proposer/nettoyer uniquement si elle peut prouver son ownership. Aucun rollback Chrome n'est implémenté ici ; jamais supprimer un onglet utilisateur.
- `close-owned` exige ownership agent. Un onglet retiré puis réadmis perd cette preuve dans le modèle.
- Les mutations ont lieu hors navigateur ; le test TOCTOU démontre explicitement que la révocation peut arriver après validation et avant/pendant l'action externe. Pas d'atomicité Chrome revendiquée. Une intégration devra définir le traitement des commandes déjà en vol et rejeter leurs résultats/événements après révocation ; on ne peut pas annuler rétroactivement un clic.

## Matrice du contrat #829

| Critère | État réel |
| --- | --- |
| Aucun accès sans grant / hors identité | Modèle offline testé uniquement |
| Races retrait/réajout, révocation, budget et tickets | Modèle offline testé, revue budget corrigée |
| Cookies/storage/JS arbitraire | Policy upstream permissive reproduite ; gate refuse les intentions non implémentées, pas un filtre CDP intégré |
| Groupe Chrome et UI de consentement | **Non implémentés** |
| Snapshot/clic/fill réels dans groupe | **Non réalisés** |
| Création/groupage/rollback réels | **Non réalisés** |
| Chromium + Canary simultanés | **Non testés** |
| Focus OS et onglet visible | **Non testés** |
| Reconnexion et événements CDP après révocation | **Non implémentés** |
| Extension/Native Host installables, update et rollback | **Non livrés** |
| Reconstitution des sources auditables | Script testé séparément, pas une installation extension |

## Installation, rollback et prochaines portes

Il n'y a volontairement **pas de commande install** dans ce livrable partiel. Ne pas utiliser l'artefact préparé dans browser-profiles comme s'il contenait ce prototype. Le Native Host déjà installé par la session source n'a pas été modifié ; les originaux `/tmp/panerelay-audit` et le cadrage source sont restés intacts.

Supprimer les seuls checkouts `.sources` créés par ce dossier suffit à retirer ses téléchargements (aucun changement global à rollback). Cette opération ne désinstalle PAS le Native Host préexistant. Une future intégration devra posséder son manifeste, faire un inventaire avant/après et refuser tout écrasement de configuration non possédée.

Suite recommandée après revue : choisir explicitement l'adaptateur fermé (ou accepter un scope moins restrictif, jamais implicitement), implémenter les hooks extension/bridge et le mapping Pi, puis tests contractuels avec API Chrome mockée avant laboratoire live. Le live nécessitera un mode local sélectionné par l'utilisateur et un geste de consentement humain ; cette session reste remote/scraping. Les profils quotidiens restent interdits sans accord séparé et backups frais vérifiés. Aucune clôture/merge de #829 ni reprise de l'umbrella à ce stade.
