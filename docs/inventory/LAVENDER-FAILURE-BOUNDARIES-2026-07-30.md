# Validation Lavender — pannes, contention et barrières device — 2026-07-30

## Résultat

Les barrières de panne de l'Android builder sont validées. La capacité reste strictement limitée à un build lourd, les annulations suppriment désormais les descendants distants, les artifacts partiels sont rejetés et les opérations device restent hors du contrat de build.

Aucune application n'a été installée, lancée, effacée ou modifiée sur un appareil pendant cette validation.

## Changements de contrat

- `run-locked.sh` retourne le code réservé `75` avec un diagnostic `capacity busy` lorsque le verrou est occupé.
- Le résultat agentique mappe le code `75` vers `capacity-busy` après rechargement de l'extension Pi.
- `run-managed.sh` crée un groupe de processus et publie son PID sous `/run/android-builder/jobs/<build-id>.pid`.
- `cancel-build.sh` permet au client d'annuler ce groupe par une seconde connexion de contrôle.
- Tous les appels GNU `timeout` utilisent `--foreground`, faute de quoi timeout crée un groupe distinct qui échappe à l'annulation du groupe parent.
- `build.sh` annule le job distant avant d'émettre `cancelled` et supprime tout artifact local partiel.
- L'escalade locale vers `SIGKILL` laisse dix secondes à cette annulation distante bornée.

## Tests automatiques

### Infra

- `tests/inventory/test-lavender-build-wrapper.sh`
  - transport indisponible avec code `255` ;
  - aucun fallback local ;
  - suppression des artifacts périmés ;
  - annulation structurée et suppression des outputs partiels.
- `tests/inventory/test-lavender-failure-boundaries.sh`
  - un seul détenteur du verrou ;
  - conflit déterministe avec code `75` ;
  - terminaison du groupe et de ses descendants ;
  - annulation d'un job enregistré par une connexion de contrôle.
- `tests/inventory/test-lavender-multi-framework-matrix.sh`
  - les seize fixtures de matrice restent vertes.

### Agents

Commande :

```bash
bun test packages/android-build-policy extensions/pi-android-build-guard
```

Résultat : **110 tests réussis, 0 échec**.

Les tests couvrent notamment :

- `capacity-busy` sans artifact ;
- indisponibilité sans fallback local ;
- timeout et annulation de groupes complets ;
- override local consommé exactement une fois et audité ;
- blocage de `adb install`, `adb shell pm clear`, `flutter install`, `installDebug` et des commandes chaînées build puis installation.

Les commandes device de ce corpus sont uniquement classifiées comme texte et ne sont jamais exécutées.

## Validation réelle Lavender

### Contention capacité 1

Deux demandes `project-test` build-only ont été démarrées simultanément sur une fixture de sommeil de huit secondes :

| Build | Résultat | Durée | Artifact |
|---|---|---:|---|
| `lavender-20260730T175134Z-efa02c1a670e` | succès | 8,8 s | aucun |
| `lavender-20260730T175134Z-14d42e4fd173` | code `75`, capacité occupée | 0,8 s | aucun |

Un seul processus lourd a donc détenu le verrou. Le second a été refusé immédiatement et proprement.

La session Pi active avait chargé l'ancienne version de l'adaptateur avant le commit et a affiché le libellé générique `failed` pour le code `75`. Le code versionné et ses tests mappe désormais ce code vers `capacity-busy`; ce libellé devient actif au prochain rechargement de Pi.

### Annulation explicite

Build `t07-cancel-live-1785433859` :

- terminaison locale : code `143` ;
- résultat structuré : `cancelled` ;
- shell distant : terminé ;
- descendant `sleep` : terminé ;
- fichier `/run/android-builder/jobs/<build-id>.pid` : supprimé ;
- artifact : aucun.

Cette validation a également révélé puis corrigé l'hypothèse GNU `timeout` : sans `--foreground`, le sous-groupe de timeout survivait à l'annulation du groupe enregistré.

### Timeout agentique

Build `lavender-20260730T175153Z-323ee94572b8` :

- timeout local : 1 seconde ;
- résultat : `timed-out` ;
- code final : `143` ;
- shell et descendant distants : terminés ;
- fichier de job : supprimé ;
- artifact : aucun.

### État final

- aucun job PID restant sous `/run/android-builder/jobs` ;
- verrou Lavender disponible ;
- aucun processus de fixture restant ;
- aucun artifact demandé ;
- `deviceOperationPerformed: false` pour toutes les demandes structurées.

## Reproduction

```bash
just lavender-failure-test
```

Les tests de politique agentique se lancent depuis le dépôt `agents` :

```bash
bun test packages/android-build-policy extensions/pi-android-build-guard
```
