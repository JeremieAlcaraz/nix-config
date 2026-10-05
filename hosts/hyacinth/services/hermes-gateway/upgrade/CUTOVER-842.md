# Cutover #842 — procédure préparée, pas encore activée

## Cible et invariants

- CT113 / Hyacinth sur Crocus, service système `hermes-gateway.service`.
- Candidat publié : `83eef741bd07d5d39d5d5ecb4b9bba022c9544fb`, Hermes 0.21.5.
- Release et venv construits au chemin définitif :
  `/root/c/hermes-agent.releases/83eef741bd07d5d39d5d5ecb4b9bba022c9544fb`.
- Préserver les auth/config/skills live et `sessions.auto_prune: false`.
- Pas de sync en place, de copie de config macOS, de changement Tailscale ou de
  nouvelle instance Telegram parallèle.

## Preuves et limites

- Linux : quatre constructeurs de bases et ancienne dépendance/source sur copie
  originale passent ; schéma 16 → 30, identité/transcripts conservés.
- Gateway candidat et legacy : deux cycles chacun en fixture ; arrêt planifié exit 0.
- Candidat sur quatre copies réelles : 253 sessions / 3 462 messages conservés,
  aucun ajout/suppression/modification de message ; prompts résolus identiques.
- Échange atomique Linux `renameat2(RENAME_EXCHANGE)` et inverse : venvs à leurs
  préfixes définitifs, retour aux inodes originaux et à la base originale vérifiés
  sur un sandbox synthétique ; aucune simulation de panne de production.
- Contrôleur : tests offline de compensation après échec backup/démarrage,
  restauration chemins/historique, distinction nouveau trafic / mutations anciennes.
- Accès indépendant 1Password aux secrets de sauvegarde vérifié.
- Restent les E2E réels Telegram/Clover/Plannotator après activation approuvée.

## Contrôle sans interruption

```bash
bash hosts/hyacinth/scripts/stage-cutover.sh --inspect
```

Copie seulement les deux scripts opérateur dans un répertoire privé, hors source
et runtime live. Attendu : ancien package 0.17.0, candidat 0.21.5, zéro agent actif,
policy auto-prune false, absence d'unité utilisateur et de journal de cutover.

## Activation — après accord exact et avertissement Telegram

Les tâches/messages Telegram peuvent être interrompus pendant la maintenance.
Prévoir quelques minutes ; ce n'est pas une durée garantie. Le PID est celui
observé lors de l'accord, pas une valeur à recopier si le contexte a changé.

```bash
bash hosts/hyacinth/scripts/stage-cutover.sh --activate \
  83eef741bd07d5d39d5d5ecb4b9bba022c9544fb 106265
```

Le contrôleur refuse un contexte inattendu : package/PID/policy, agent actif,
backup en cours, ancienne tentative ou unité utilisateur présente.

1. Verrou opérateur et journal privé durable.
2. Marqueur d'arrêt planifié du PID vérifié, puis arrêt du service système.
3. Snapshot Restic final après arrêt, résultat et ID/time du snapshot vérifiés.
4. Copie froide **complète** du runtime, y compris fichiers inconnus du backup,
   symlinks et permissions ; contrôle historique.
5. Échange atomique du runtime original et de sa copie, puis échange du répertoire
   source original et d'un symlink vers la release. Le nouveau venv ne bouge jamais.
6. Démarrage système ; PID/version/state et connexion Telegram du nouveau PID exigés.
7. Policy no-prune, conservation des anciennes lignes et intégrité des quatre bases.
8. Résultat `activated_pending_e2e`, pas `certified` : vérifier les échanges réels,
   Clover et Plannotator sans exposer de secrets ni multiplier les messages payants.

Toute exception après capture du runtime provoque une compensation : arrêt du
candidat, inverse des échanges, vérification des inodes/historique d'origine,
puis redémarrage ancien package 0.17.0. Le runtime en échec reste préservé.
Une panne du processus/hôte requiert inspection du journal et des inodes avant
reprise ; le contrôleur ne prétend pas réparer automatiquement une coupure électrique.

## Retour arrière explicite après observation

```bash
bash hosts/hyacinth/scripts/stage-cutover.sh --rollback \
  83eef741bd07d5d39d5d5ecb4b9bba022c9544fb <PID-candidat-observé>
```

Nouvel accord d'interruption nécessaire. Les messages/tâches reçus après le snapshot
peuvent nécessiter réconciliation : le runtime candidat est préservé, mais pas
fusionné dans l'ancien. Ne jamais effacer les chemins `.previous-842` ou le journal
`/root/.local/state/hermes-upgrade-842/cutover.json` pour forcer une nouvelle tentative.
