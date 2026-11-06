# Mimibook sur Buttercup

Buttercup exécute le workspace live canonique directement depuis le miroir Mutagen :

```text
Marigold ~/code/mimibook
  -> /srv/mimibook/repo sur Buttercup
  -> systemd -> Process Compose
       -> Hono watch 127.0.0.1:8766
       -> PDF Review Vite HMR 127.0.0.1:5173
       -> Book Cover Vite HMR 127.0.0.1:5174
       -> proxy unique 127.0.0.1:8765
```

Le profil applicatif autoritatif reste `process-compose.mimibook.yaml` dans le dépôt Mimibook. Infra ne le duplique pas : `mimibook.service` le lance depuis `/srv/mimibook/repo`.

## Frontières

- source autoritative : `~/code/mimibook` sur Marigold ;
- miroir reconstructible : `/srv/mimibook/repo` ;
- dépendances et caches : chemins ignorés du miroir et `/var/cache/mimibook` ;
- état durable Review Core : `/var/lib/mimibook` ;
- runtime épinglé : `/opt/infra/mimibook` ;
- chat IA : désactivé jusqu’à la certification complète des worktrees, previews, approbations et credentials dédiés ;
- publication `svc:mimibook`, backup et Notion : issues séparées.

Les propositions distantes utilisent une frontière séparée : dépôt bare sous `/srv/mimibook/git`, worktrees sous `/srv/mimibook/workspaces`, contrôleur local sous l’identité `mimibook-git` et état sous `/var/lib/mimibook-workspaces`. Voir [`workspaces/README.md`](workspaces/README.md). Aucun de ces chemins ne transforme le miroir runtime en checkout Git.

Le runtime refuse de converger sans marker `.MIMIBOOK_MUTAGEN_MIRROR` en `root:mimibook:444`. L’apply écrit le commit du checkout canonique dans `/opt/infra/mimibook/source.env` afin que Review Core puisse ancrer ses sessions sans `.git` sur Buttercup. Il ne clone aucun dépôt, ne fabrique aucun artefact de release et ne committe/pousse jamais Git.

## Commandes

```bash
just host-apply buttercup                 # dry-run repository-only
just host-apply buttercup apply           # approbation runtime obligatoire
just host-check buttercup                 # lecture seule
just mimibook-runtime-smoke               # rebuild PDF + tests de récupération
just mimibook-runtime-test                # fixture runtime offline
just mimibook-workspace-plan              # plan contrôleur, sans SSH
just mimibook-workspace-test              # worktrees fixtures offline
just mimibook-workspace-apply buttercup   # mutation séparément approuvée
just mimibook-workspace-check              # check live lecture seule
```

Le smoke live teste les routes picker/review/cover, le rebuild PDF, la récupération du backend par Process Compose et la récupération globale par systemd. Les quatre listeners doivent rester strictement loopback et Docker/Podman/nerdctl doivent rester absents.

## Cache des gestionnaires de paquets

`converge-cache.sh` déclare `mimibook:mimibook` comme propriétaire des arbres
Corepack et pnpm-store, et répare les anciens fichiers créés par root sans suivre
les liens symboliques. L’installateur exécute `corepack enable` comme root pour
les shims, puis prépare pnpm sous l’utilisateur `mimibook`. Le check détecte les
dérives de propriétaire et vérifie pnpm sous cette même identité, depuis la racine
du projet. `check-package-managers.py` refuse une divergence des cinq pins du
workspace avant l’installation et lors du check live. Le cache pnpm est configuré
par `pnpm_config_store_dir`, préfixe attendu depuis pnpm 11.

Le répertoire partagé `/etc/mimibook` appartient à `root:mimibook-workspaces`
en `0750`, comme le déclare l’installateur du contrôleur. La configuration Clover
conserve ce groupe pour que `mimibook-git` puisse lire sa configuration ; les
permissions des fichiers de credentials restent spécifiques à chaque service.

Pour réparer uniquement ces caches et redémarrer le service, sans réinstaller les
paquets système ni changer les données ou la publication réseau :

```bash
just mimibook-cache-repair             # plan sans mutation
just mimibook-cache-repair apply       # appliquer après autorisation
just host-check buttercup
bash tests/inventory/run-mimibook-cache-live.sh  # fixture temporaire Linux/root
```

La réparation installe aussi l’installateur, le check et l’unité systemd corrigés
sur le host, puis recharge systemd.
Le test Linux/root `tests/inventory/test-mimibook-cache.sh` reproduit un cache
root-owned, vérifie l’écriture comme `mimibook`, l’idempotence et l’isolation des
liens symboliques. Il utilise uniquement un répertoire temporaire.

## Réparation ciblée de Node

La réparation demandée après l'audit Pi #865 a été appliquée le **6 novembre 2026 à 09:16:25 UTC** : Node **22.14.0 → 22.23.4**, dernière révision officielle de la branche 22 à cette date. Le pin et le SHA256 Linux x64 sont déclarés dans `runtime-versions.conf`. Cela corrige le minimum de Pi sans changer de version majeure ; le portage du SDK vers Pi 1.4.0 reste à réaliser.

```bash
just mimibook-node-upgrade                 # plan local, sans SSH
just mimibook-node-upgrade status          # reçu distant, lecture seule
# Opération one-shot déjà terminée : ne pas rejouer.
# just mimibook-node-upgrade apply
PYTHONDONTWRITEBYTECODE=1 python3 tests/inventory/test-mimibook-node-upgrade.py
```

`upgrade-node.py` vérifie le host, les pins inchangés hors Node, le marker du miroir, l'état des services et les routes avant intervention. Il vérifie l'archive officielle, les imports Pi/SQLite et pnpm en cache sous l'identité `mimibook` avant arrêt. Le timer Restic est suspendu pendant la bascule et rétabli même si celle-ci échoue. Aucun APT, installation pnpm, appel modèle ou changement de données n'est inclus.

Le reçu `/opt/infra/mimibook/node-upgrade/receipt.json` interdit un nouvel apply, y compris après un échec ou une perte de transport : inspecter `status` et préparer une reprise distincte. Le reçu final indique `complete`, les routes saines et le timer actif. Le contrôle indépendant a confirmé les **10 processus Node** du service sur le runtime courant et l'accès HTTPS canonique dans un navigateur.

L'ancien Node est conservé sous `/opt/infra/mimibook/node.before-22.23.4` et les anciens pins sous `/opt/infra/mimibook/node-upgrade/runtime-versions.before.conf`. Un retour arrière opérateur nécessiterait l'arrêt coordonné du timer et du service, la conservation du nouveau Node sous un autre nom, la remise en place de l'ancien Node et de ses pins, puis le redémarrage et les contrôles. Aucun retour arrière ni restauration de données n'a été exécuté.

## Validation live #737

La convergence sur Buttercup a validé les quatre processus, les versions épinglées, le rebuild PDF et sa publication dans `__build-status`, puis la récupération d’un enfant et du superviseur complet. Un défaut TypeScript injecté temporairement depuis l’alpha Marigold a rendu le check rouge ; la restauration exacte du fichier et un flush Mutagen ont ramené automatiquement le runtime au vert. Le checkout est resté inchangé après le test.
