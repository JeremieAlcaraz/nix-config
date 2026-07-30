# Validation Lavender multi-framework — 2026-07-30

## Résultat

La matrice Android réelle est validée sur quatre familles de projets :

- MimiFit — Android Compose, toolchain Nix propre au dépôt ;
- CrossPaste — Gradle/Kotlin Multiplatform/Compose ;
- Phone Snippet — Flutter ;
- create-t3-turbo — Expo/React Native.

Les 16 scénarios ont été exécutés en série sur Lavender via le contrat structuré `android_remote_build`. Aucun scénario n'a installé, lancé ou modifié une application sur un appareil. Tous les résultats déclarent `deviceOperationPerformed: false`.

L'automatisation reproductible se trouve dans `hosts/lavender/scripts/multi-framework-matrix.sh`. Son test isolé `tests/inventory/test-lavender-multi-framework-matrix.sh` simule les transports et valide les 16 transitions sans solliciter Lavender.

## Matrice exécutée

| Projet | Test build-only | Lint/validation build-only | APK rapatrié | Compilation cassée |
|---|---|---|---|---|
| MimiFit | `lavender-20260730T165857Z-0a2bccdf9e19` — 10,4 s | `lavender-20260730T165510Z-6c24ce8b59fa` — 14,7 s | `lavender-20260730T170140Z-4973d5510fae` — 14,4 s | `lavender-20260730T172010Z-967790a8bee8` — échec attendu, 47,0 s |
| CrossPaste | `lavender-20260730T170158Z-8122241a7870` — 26,9 s | `lavender-20260730T170840Z-4203aa7133de` — 7,1 s | `lavender-20260730T170853Z-2f348a9e6ca7` — 10,9 s | `lavender-20260730T172104Z-f87e8d75d01b` — échec attendu, 471,2 s |
| Phone Snippet | `lavender-20260730T170908Z-49c1d7fe263b` — 21,6 s | `lavender-20260730T170934Z-fc724018e89d` — 29,5 s | `lavender-20260730T171009Z-cf30dd17dfd3` — 38,7 s | `lavender-20260730T172900Z-1bb073914c04` — échec attendu, 27,0 s |
| create-t3-turbo | `lavender-20260730T171052Z-530b89c76ff0` — 31,0 s | `lavender-20260730T171126Z-817b71f52e7c` — 31,3 s | `lavender-20260730T171201Z-d01454597bb3` — 441,2 s | `lavender-20260730T172932Z-811a2bcb3da5` — échec attendu, 11,6 s |

Les huit parcours build-only n'ont créé ni rapatrié d'artifact.

## Artifacts

Le manifeste machine-readable complet est versionné dans `docs/inventory/LAVENDER-MULTI-FRAMEWORK-ARTIFACTS-2026-07-30.json`.

| Projet | Artifact | Taille | SHA-256 | ABI |
|---|---|---:|---|---|
| MimiFit | `MimiFit-debug.apk` | 48 977 010 | `ee1025148b1bfcdb14ecfbc66ff26320f94d2eb8d8d7e7152de3b60de1b47f8f` | arm64-v8a, armeabi-v7a, x86, x86_64 |
| CrossPaste | `crosspaste-debug.apk` | 84 772 821 | `880a75452b55d582ce7cfda50c42421367c1f7ad1f9017ef7a19a822b5012d18` | arm64-v8a, armeabi-v7a, x86, x86_64 |
| Phone Snippet | `typing-hero-debug.apk` | 147 029 250 | `a04c30b386fbba036f30d080efe6ea54a0823b377d154ff61aca9ee155749e65` | arm64-v8a, armeabi-v7a, x86_64 |
| create-t3-turbo | `create-t3-turbo-expo-debug.apk` | 71 422 075 | `4cba9871cfc7a46033345c3aa654d4f134437ee77eabe3b92a5a72c046d3fe93` | arm64-v8a uniquement |

Chaque archive a passé :

- présence et type de fichier ;
- lecture ZIP intégrale ;
- SHA-256 ;
- présence de `AndroidManifest.xml` ;
- SHA-256 et taille du manifeste binaire ;
- inventaire des ABI natives.

## Validation négative

Pour chaque projet, une copie Git temporaire et isolée a reçu une erreur syntaxique dans une source compilée. Avant chaque demande, un faux `old.apk` a été placé dans la destination attendue.

Les quatre builds :

- ont retourné un code non nul ;
- ont été classés `failed` ;
- n'ont rapporté aucun artifact ;
- ont supprimé intégralement la destination périmée ;
- n'ont effectué aucune opération device.

Les dépôts sources n'ont pas reçu les erreurs injectées.

## Hypothèse framework détectée

CrossPaste combine Kotlin 2.3.20 et AGP 8.9.1. Le moteur Android Lint embarqué par AGP 8.9 refuse les métadonnées Kotlin 2.3 (`binary version 2.3.0, expected 2.1.0`). Son ktlint existant révèle par ailleurs une dette de style applicative étendue qui ne relève pas de cette story.

Le profil Lavender `project-lint` utilise donc une compilation Kotlin Android stricte et fail-fast. Il ne désactive aucune règle globale et ne reformate pas l'application. L'incompatibilité Android Lint reste explicitement documentée jusqu'à alignement futur d'AGP et Kotlin.

## Reproduction

Test isolé :

```bash
just lavender-matrix-test
```

Matrice réelle, sérialisée par le verrou Lavender :

```bash
just lavender-matrix
```

Une destination explicite peut être fournie :

```bash
just lavender-matrix /tmp/lavender-matrix-evidence
```

Cette commande est build-only : elle n'appelle ni ADB, ni installation, ni lancement d'application.
