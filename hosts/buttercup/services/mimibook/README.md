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

## Validation live #737

La convergence sur Buttercup a validé les quatre processus, les versions épinglées, le rebuild PDF et sa publication dans `__build-status`, puis la récupération d’un enfant et du superviseur complet. Un défaut TypeScript injecté temporairement depuis l’alpha Marigold a rendu le check rouge ; la restauration exacte du fichier et un flush Mutagen ont ramené automatiquement le runtime au vert. Le checkout est resté inchangé après le test.
