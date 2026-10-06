# Hermes gateway

Hyacinth runs the Hermes gateway and associated scheduled/tooling integration. This directory owns the systemd declaration, Clover provider contract, runtime sync exclusions, Plannotator wrapper and operational design notes. Host-level convergence remains under `../../scripts/`.

## Dictionnaire STT

- [Recherche initiale](STT-DICTIONARY-RESEARCH.md) : limites Whisper et choix V1.
- [Contrat offline du dictionnaire](STT-DICTIONARY-CONTRACT.md) : API commune,
  ownership, chemins privés et frontières entre #849, #850, #851 et #846.

Le composant offline ne vaut pas activation du plugin ni certification des backups.
