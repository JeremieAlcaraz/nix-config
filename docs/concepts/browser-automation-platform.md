# Plateforme navigateur distante partagée

- **Statut :** architecture validée, implémentation planifiée
- **Propriétaire transversal :** dépôt `infra`
- **Dépôts concernés :** `infra`, futur `browser-broker`, `agents`, `browser-profiles`, `browser-scraping`, `mimimacro`
- **Epics liées :** MimiMacro #16, MimiJob #25, Agents #87 et #93
- **URL cible :** `https://host.tailnet.example`
- **Host retenu :** Browallia, VMID `161` sur Daisy, `local-zfs`
- **Ressources retenues :** 4 vCPU, 8192 Mio RAM, 64 Gio disque

## 1. Décision

Construire une VM Proxmox dédiée qui possède un Chrome graphique permanent, un profil `scraping` persistant et authentifié, et des contextes `e2e-clean` jetables. Chrome est accessible directement par une GUI privée KasmVNC. Toute automatisation passe par un Browser Broker ; CDP reste local à la VM.

Pi conserve à terme un seul outil `agent_browser`, dont le transport par défaut pointe vers le Broker distant. L'utilisateur contrôle explicitement son mode et son identité avec des commandes slash Pi ; le modèle ne peut pas changer ces réglages et aucune panne distante ne déclenche de fallback local silencieux. MimiMacro consomme une capacité plus étroite `recipe-authoring`. Marigold cesse d'héberger le runtime scraping permanent uniquement après validation du backup, de la restauration, de la concurrence et du rollback, tout en gardant `pro` sur Chromium et `perso`/`finance` sur Chrome Canary pour le mode local explicite.

```text
un navigateur central faisant autorité
→ plusieurs clients distants
→ aucun profil synchronisé entre plusieurs writers
```

## 2. État actuel vérifié sur Marigold

### Runtime

`~/code/browser-scraping` possède actuellement :

- le profil canonique `runtime/profiles/scraping` ;
- Chrome visible sur CDP loopback `9222` ;
- un clone headless jetable sur `9223` ;
- les tests, extensions et politiques de sécurité du runtime.

Le profil contient cookies, sessions, `Local State`, localStorage, IndexedDB et état d'extensions. Il est exclu de Git.

### Backup

`~/code/browser-profiles` possède le recovery chiffré :

```text
rclone:gdrive_backup:browser-profiles
```

Le LaunchAgent actif `com.jeremie.browser-profiles.backup` vérifie l'échéance toutes les 900 secondes. La sauvegarde devient normalement due le dimanche à 18:00 et SwiftDialog demande la fermeture des navigateurs avant de sauvegarder :

- `finance` ;
- `perso` ;
- `pro` ;
- `scraping`.

Le dernier snapshot scraping observé le 21 septembre 2026 est `2572687b`. Le clone headless est exclu. Les restaurations sont réalisées en staging et ne remplacent jamais automatiquement un profil actif.

Restic reste un mécanisme de backup et de restauration, jamais une synchronisation live de profils.

## 3. Topologie cible

```text
                              CLIENTS
                                 │
          ┌──────────────────────┼──────────────────────┐
          │                      │                      │
          ▼                      ▼                      ▼
 Pi sur Marigold            MimiMacro              E2E et autres
 agent_browser              sur Petunia            applications
          │                      │                      │
          └──────────────────────┼──────────────────────┘
                                 ▼
                    API PRIVÉE DU BROWSER BROKER
                         VM Proxmox dédiée
                                 │
                ┌────────────────┼────────────────┐
                │                │                │
                ▼                ▼                ▼
         Lease manager      Policy engine    Resource reaper
                │                │                │
                └────────────────┼────────────────┘
                                 ▼
                         Agent Browser CLI
                                 │
                         CDP loopback-only
                                 │
             ┌───────────────────┴───────────────────┐
             ▼                                       ▼
 profil scraping persistant                 contextes e2e-clean
 authentifié et sauvegardé                 jetables et non sauvegardés
             │
             ▼
 Chrome graphique sur écran virtuel
             │
             ▼
 KasmVNC sur HTTPS privé Tailscale
```

```mermaid
flowchart TD
    Pi["Pi sur Marigold"]
    Macro["MimiMacro sur Petunia"]
    Apps["E2E et autres applications"]

    subgraph Host["VM Browser Host"]
        Broker["Browser Broker API"]
        Lease["Leases et onglets"]
        Policy["Capability profiles"]
        Reaper["Reaper et budgets"]
        AB["Agent Browser persistant"]
        Chrome["Chrome graphique"]
        Scraping["Profil scraping"]
        E2E["Contextes e2e-clean"]
        GUI["KasmVNC"]
    end

    Restic["Restic chiffré"]
    Drive["Google Drive"]

    Pi --> Broker
    Macro --> Broker
    Apps --> Broker
    Broker --> Lease
    Broker --> Policy
    Lease --> AB
    Policy --> AB
    Reaper --> Lease
    AB --> Chrome
    Chrome --> Scraping
    AB --> E2E
    GUI --> Chrome
    Scraping --> Restic
    Restic --> Drive
```

## 4. VM plutôt que LXC

| Critère | VM dédiée | LXC non privilégié | Décision |
| --- | --- | --- | --- |
| Kernel | kernel invité derrière l'hyperviseur | kernel Daisy partagé | VM : meilleure isolation |
| Sandbox Chrome | comportement Linux standard | adaptations possibles user namespaces/seccomp | VM : moins d'exceptions |
| Web non fiable | frontière VM | frontière kernel hôte | VM : blast radius réduit |
| Xfce, D-Bus, KasmVNC | installation desktop classique | intégration plus spécifique | VM : plus prévisible |
| Keyring | cycle de vie desktop complet | davantage couplé à la session LXC | VM : restore simplifié |
| Ressources | plus coûteuse | plus légère | coût accepté |
| Portabilité | guest autonome | dépend davantage du node | VM : meilleure mobilité |

Configuration retenue et déclarée dans l'issue infra #802 :

```text
Browallia
VMID 161
Daisy / local-zfs
Debian 12
4 vCPU
8 Gio RAM
64 Gio disque
Xfce
Chrome Stable
KasmVNC
Tailscale
```

Le contrôle croisé a écarté le VMID 102, libre dans Proxmox mais encore réservé dans Git par Whitelily (`retired`). Le VMID 161 est libre dans les deux sources et poursuit la séquence récente des guests Daisy.

## 5. GUI Chrome directe

`https://host.tailnet.example` affiche directement Chrome via KasmVNC. Chrome démarre maximisé comme une application normale, pas en kiosk : onglets, extensions, paramètres, connexion et MFA restent utilisables.

Fermer le viewer ne ferme pas Chrome. L'administration reste séparée via Tailscale SSH et console Proxmox.

Un mode global **human-control** suspend l'automatisation avant une intervention GUI. À la reprise, le Broker réconcilie les onglets et invalide les références DOM obsolètes.

## 6. Browser Broker

Le Broker est un service d'infrastructure, pas un assistant IA. Stack proposée :

| Sujet | Choix |
| --- | --- |
| Dépôt | nouveau dépôt privé `browser-broker` |
| Langage | TypeScript |
| Runtime | Node 22 |
| HTTP | Hono |
| Validation | Zod ou TypeBox |
| État durable | SQLite |
| Navigateur | `agent-browser` persistant |
| Supervision | systemd |
| Dashboard | frontend statique du Broker |

Modules : authentification clients, leases, registre d'onglets, capability profiles, queue, adaptateur Agent Browser, reaper, artefacts, audit, santé et dashboard human-control.

API initiale :

```text
POST   /v1/leases
GET    /v1/leases
POST   /v1/leases/{id}/commands
POST   /v1/leases/{id}/heartbeat
POST   /v1/leases/{id}/release
POST   /v1/human-control
DELETE /v1/human-control
GET    /health
```

CDP reste loopback-only et n'est jamais l'API cliente.

## 7. Leases et durées

Un lease réserve temporairement un onglet ou un contexte. Chaque commande exige son `leaseId`. Un autre client reçoit un autre onglet ou attend.

| Classe | Durée initiale | Renouvellement | Maximum |
| --- | ---: | --- | ---: |
| lecture simple | 2 min | aucun | 5 min |
| recipe authoring | 5 min | heartbeat | 15 min |
| E2E | 10 min | heartbeat | 30 min |
| opérateur | 15 min | heartbeat | 60 min |
| contrôle humain | 30 min | extension explicite | 2 h |

Le modèle ne choisit jamais un TTL arbitraire. Le heartbeat attendu est de 30 secondes. À la release ou à l'expiration, le Broker annule le reste, ferme l'onglet automatisé ou le contexte jetable, invalide les références et expire les artefacts temporaires.

## 8. Onglets, mémoire et nettoyage

Valeurs initiales :

```text
8 onglets automatisés globaux
3 onglets par client
2 contextes e2e-clean simultanés
```

Le reaper détecte leases expirés, onglets orphelins, contexts abandonnés, clients morts et artefacts expirés. Sous pression mémoire il :

1. refuse de nouveaux leases ;
2. ferme les onglets automatisés non réservés les moins récents ;
3. supprime les contexts jetables inactifs ;
4. préserve les onglets manuels ;
5. redémarre Chrome proprement uniquement en dernier recours.

## 9. Capability profiles

### `recipe-authoring`

Pour MimiMacro. Autorise navigation bornée, snapshots, texte/HTML visibles, screenshots, scroll, tests de locators, aperçus et **actions déclaratives autorisées**.

Le format initial MimiMacro `extract`, `reveal`, `wait` évolue de manière versionnée pour représenter explicitement les clics nécessaires :

```json
{
  "type": "click",
  "locator": { "role": "button", "name": "Afficher le numéro" },
  "expect": { "visible": ".phone-number" },
  "timeoutMs": 3000,
  "maxAttempts": 1
}
```

Un clic doit préciser locator, origine autorisée, résultat attendu, timeout, tentatives et possibilité de navigation. Sont permis les clics de révélation, navigation et préparation déterministes testés dans un brouillon. Sont refusés par défaut : achat, candidature, message, suppression, confirmation transactionnelle, soumission irréversible et clic libre décidé par le modèle.

Les futurs `fill`, `select` ou `submit` suivent la même politique et nécessitent une classification explicite. L'IA propose ; le validateur déterministe teste ; l'humain approuve les actions sensibles.

Le profil refuse cookies/storage, JavaScript arbitraire, uploads/downloads non autorisés et publication de recette.

### `e2e-clean`

Autorise navigation, clic, fill, select, attentes, screenshots, console et réseau dans un contexte jetable. Le profil scraping canonique n'est pas utilisé par défaut.

### `operator`

Expose la surface Agent Browser personnelle élargie avec confirmations et politiques de domaine/action.

### `human-control`

Suspend les nouveaux leases automatiques, laisse finir le court, annule proprement le long et ne fournit aucune commande d'agent jusqu'à reprise.

## 10. Latence et performance

Le transport distant ne doit pas rendre les actions perceptiblement lentes. Estimation avant mesure :

| Composant | Estimation |
| --- | ---: |
| RTT Tailscale local | 2–15 ms |
| Auth/routage Broker | 1–10 ms |
| Queue sans contention | 1–20 ms |
| Adaptateur persistant | 5–30 ms |
| Overhead typique total | 10–60 ms |

Objectifs hors temps Chrome/site :

```text
commande simple : p50 < 50 ms, p95 < 100 ms
séquence batchée : overhead p95 < 150 ms
création e2e-clean : p95 < 2 s
acquisition onglet scraping prêt : p95 < 500 ms hors contention
```

Le Broker conserve une connexion Chrome et un runtime Agent Browser persistants. Il ne lance pas un nouveau processus par clic. Il accepte des batches cohérents comme `click → wait → snapshot` pour éviter des allers-retours inutiles.

La bascule distante n'a lieu qu'après benchmark reproductible. Les navigations Web restent dominées par le rendu et le réseau du site, souvent de 500 ms à plusieurs secondes.

## 11. Clients

### Pi

`pi-agent-browser-native` reste l'unique extension et l'unique outil navigateur. Il contient deux transports, mais chaque processus Pi possède un seul mode actif et chaque commande est exécutée une seule fois :

```text
agent_browser
└── mode du processus Pi
    ├── remote → Browser Broker → Browallia / scraping
    └── local  → profil d'automatisation séparé

profil quotidien Chromium/Canary/Brave
└── extension à geste utilisateur → activeTab uniquement
```

Le choix n'est pas inféré depuis l'URL ou la commande. En mode distant, une commande non supportée ou un Broker indisponible échoue explicitement ; il n'existe aucun fallback local silencieux.

Les contrôles sont des commandes slash utilisateur enregistrées par `pi-agent-browser-native`, jamais des tools appelables par le modèle :

```text
/agent-browser-set-mode local|remote
/agent-browser-set-profile scraping|pro|perso|finance
/agent-browser-status
```

Sans argument, les deux commandes de sélection ouvrent un picker et fournissent l'autocomplétion. Le footer affiche toujours le mode et l'identité actifs. La configuration globale mémorise séparément `remoteProfile=scraping` et le dernier alias local ; un changement s'applique au processus courant après attente idle et devient le défaut des futurs processus, sans reconfigurer silencieusement les autres Pi déjà ouverts.

Transitions :

- `local → remote` ferme/libère seulement la session d'automatisation possédée par l'extension, persiste le mode puis acquiert un lease au prochain appel ;
- `remote → local` libère le lease et le heartbeat puis utilise un profil d'automatisation séparé au prochain appel ;
- aucune transition ne lance, attache ou modifie directement le `user-data-dir` canonique d'un profil quotidien.

Après certification T11, le défaut global est `remote/scraping`. Le mode local Agent Browser reste isolé des profils quotidiens. Les identités `pro`, `perso` et `finance` utilisent un pont `activeTab` à geste utilisateur lorsqu'une session locale authentifiée est nécessaire ; leur mapping exact reste hors du routage Agent Browser. `e2e-clean` reste un contexte jetable par opération, pas une identité persistante. Le vieux profil scraping Mac n'est jamais le fallback local final.

### MimiMacro

MimiMacro utilise un credential dédié au scope `profile:recipe-authoring`, sans `operator` ni `human-control:write`. Le Browser Host évite un worker navigateur propre à Petunia. `activeTab` reste le parcours de sélection visuelle et un handoff explicitement autorisé si la session doit rester locale ; une panne Broker ne le déclenche jamais automatiquement.

Découpage approuvé : Infra T14/#815 livre le provider HTTP v1 (leases/heartbeat/release, observations bornées, annulation, refus et états Studio), prouvé sur pages synthétiques. MimiMacro #20 consomme ce provider pour URL/chat et candidats ; #21 possède autofix et preuves d'actions interactives ; #22 WTTJ ; #23 LinkedIn ; #24 la certification croisée avec MimiJob. Le Broker garde politiques/profil/leases, le Hub garde règles de sites/recettes/publication et MimiJob garde la revue Inbox/données canoniques. Ne pas faire dépendre #815 des livraisons métier qu'il doit permettre.

La pause #801/#815 reste effective. Readiness/ownership et backup/restore (#813) doivent être vérifiés avant un essai runtime distinctement approuvé ; aucune activation de profil persistant, credential ou déploiement Petunia n'est incluse dans ce recadrage. Les preuves simulées, connexion réelle et déploiement sont des jalons séparés. Une perte réseau impose un release tenté puis expiration/reaper et réconciliation bornée, pas une promesse de cleanup immédiat. Voir le [plan T14](../../_factory/epic-shared-browser-automation-platform/tasks-plan.md).

### MCP

MCP pourra devenir un adaptateur futur. Le contrat HTTP reste canonique ; l'extension Pi native conserve la meilleure UX d'artefacts, sessions et erreurs.

## 12. Backup et restauration

### Phase additive

Jusqu'à certification du restore distant, Marigold continue de sauvegarder les quatre profils et le profil local reste intact.

### Repository Browser Host

Cible proposée, à confirmer avant initialisation :

```text
rclone:gdrive_capsule:browser-broker
```

Rétention proposée : 7 daily, 8 weekly, 6 monthly.

Inclus : `Local State`, profil scraping, keyring nécessaire, extensions, inventaire packages, configuration durable Broker et SQLite approprié.

Exclus : e2e-clean, caches, crashes, locks Chrome, sockets CDP, downloads, screenshots temporaires, leases, artefacts expirables, mot de passe Restic et credentials clients.

### Fenêtre cohérente automatique

```text
drain des nouveaux leases
→ attente bornée des leases actifs
→ refus si human-control actif
→ arrêt propre de Chrome
→ vérification processus et ports fermés
→ copie cohérente de staging
→ snapshot Restic
→ rétention et check
→ redémarrage Chrome et Broker
→ smoke GUI/CDP/session
→ reprise de la queue
```

Un échec ne prune jamais le dernier snapshot utile.

### Restore

Le restore cible un staging ou une VM de validation. Il vérifie structure, SQLite, keyring, extensions, démarrage Chrome et smoke authentifié borné sans afficher de cookies. L'activation en production est séparée et gardée.

## 13. Migration Marigold de quatre à trois profils

Après backup et restore distants certifiés :

1. créer un dernier snapshot scraping tagué sur Marigold ;
2. préserver tous les snapshots `profile:scraping` et le repository legacy ;
3. retirer `scraping` de l'inventaire actif sans supprimer l'historique ;
4. faire passer SwiftDialog de quatre à trois profils et vérifier le mapping `pro→Chromium`, `perso→Canary`, `finance→Canary` utilisé par les commandes Pi ;
5. adapter textes, progression et assertions ;
6. retirer la demande de fermer le Chrome scraping local ;
7. vérifier que le LaunchAgent existant reste l'unique due controller ;
8. garder le profil local pendant la fenêtre de rollback ;
9. supprimer le runtime seulement par une tâche finale approuvée séparément.

```text
Marigold dimanche             Browser Host automatique
├── finance                   └── scraping
├── perso
└── pro
```

## 14. Migration par étapes

### A — Plateforme additive

Provisionner VM, GUI et Broker sans modifier Marigold. Valider `e2e-clean`, puis créer le profil Linux scraping et effectuer les connexions manuellement.

### B — Clients distants

Ajouter le transport Pi, les commandes slash utilisateur, le footer d'état et le registre d'alias locaux ; comparer preuves locales/distantes et connecter MimiMacro à `recipe-authoring`. Pendant cette phase, le défaut existant reste local afin d'éviter un cutover implicite.

### C — Distant par défaut

Après benchmark, persister `remote/scraping` comme défaut de `agent_browser`. Garder le mode local sélectionnable explicitement pour les alias Chromium/Canary, sans fallback automatique et sans vieux profil scraping local.

### D — Backup cutover

Certifier snapshot, check et restore isolé. Retirer ensuite seulement scraping du job Mac.

### E — Retrait final

Après fenêtre de rollback, arrêter et supprimer uniquement le runtime/clone scraping locaux avec approbation explicite. Conserver le mode local Pi et ses identités `pro`, `perso`, `finance`, ainsi que le dépôt, la documentation et les snapshots selon rétention.

## 15. Coordination avec les epics existantes

- **MimiMacro #16 :** conservée. #20, #23 et #24 consomment le Broker partagé. `activeTab` reste un fallback, pas l'unique provider authentifié.
- **MimiJob #25 :** inchangée. MimiJob possède l'Inbox et les données, pas le navigateur.
- **Agents #87/#93 :** réutiliser leur threat model credentials/OTP/session et leur redaction. Aucun second credential broker.
- **Browser Scraping #30 :** historique de la précédente séparation runtime/recovery, non rouvert.
- **Infra :** aucune epic existante ne couvre la plateforme complète.

## 16. Umbrella epic

Une umbrella epic coordonne plusieurs workstreams et dépôts sans déplacer leur ownership :

```text
Umbrella epic infra
├── VM, GUI, Tailscale et backup
├── Browser Broker
├── transport Agent Browser
├── migration browser-profiles
├── retrait browser-scraping
└── intégration MimiMacro
```

Lorsqu'un workstream devient important, une epic locale reliée peut détailler son exécution. Les liens restent bidirectionnels et l'umbrella conserve les critères de sortie transverses.

## 17. Invariants de sécurité

- CDP loopback-only.
- GUI et API privées Tailscale ; Funnel interdit.
- Profils, cookies, keyrings, archives, artefacts et credentials hors Git.
- Capability profiles deny-by-default.
- Isolation stricte entre leases clients.
- TTLs et capacités bornés côté serveur.
- Redaction avant sortie model-visible.
- Human-control avant login, MFA ou changement d'extension.
- Aucun contournement de CAPTCHA.
- Restore en staging avant activation.
- e2e-clean ne partage pas scraping par défaut.
- Un seul writer du profil scraping pendant les cutovers.
- Un processus Pi possède un seul mode navigateur actif ; aucune commande n'est dupliquée localement et à distance.
- Seul l'utilisateur change mode/profil via slash command ; aucun tool modèle équivalent.
- Mode/profil actifs visibles dans le footer et via une commande de statut.
- Aucune panne Broker ne déclenche de fallback local silencieux.
- Les alias locaux sont allowlistés et ne ferment jamais une fenêtre utilisateur ; réutilisation sûre ou refus d'un second writer.

## 18. Definition of done

- L'URL privée affiche directement Chrome.
- Login, MFA et extensions fonctionnent dans la GUI.
- Deux clients obtiennent des onglets distincts et les expirations nettoient correctement.
- Ressources, onglets et processus restent bornés.
- Les budgets de latence sont mesurés et respectés.
- `agent_browser` sur Marigold utilise `remote/scraping` comme mode normal visible.
- `/agent-browser-set-mode`, `/agent-browser-set-profile` et `/agent-browser-status` sont certifiées, persistantes et réservées à l'utilisateur.
- Le mode local explicite résout `pro→Chromium`, `perso→Canary`, `finance→Canary` sans fallback automatique ni profil scraping Mac.
- `e2e-clean` est isolé et jetable.
- `recipe-authoring` sait tester des clics déclaratifs sans autoriser d'actions irréversibles.
- MimiMacro génère/teste WTTJ et livre `job-post@1` à MimiJob.
- LinkedIn fonctionne via profil distant ou fallback `activeTab`, sans cookie exposé.
- Backup automatique et restore isolé passent.
- SwiftDialog Mac sauvegarde exactement `finance`, `perso`, `pro` après cutover.
- Les snapshots scraping historiques restent restaurables.
- Le runtime Mac est retiré seulement après rollback validé.
