# Backup (placeholder)

V1 : pas de backup actif — les traces iii sont conservées en mémoire engine (max 1M spans).

Cette section sera complétée par **TASK-PIIII-014** (backup des traces iii, rétention, export OTLP éventuel vers Tempo).

## Stratégie cible

- Snapshot quotidien des traces et configurations
- Rétention 30 jours
- Cible : `rclone:gdrive_capsule:wisteria` (cohérent avec cosmos/peony) ou équivalent local-zfs
- Restore runbook à rédiger