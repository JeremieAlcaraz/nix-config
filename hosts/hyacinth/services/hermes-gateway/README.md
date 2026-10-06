# Hermes gateway

Hyacinth runs the Hermes gateway and associated scheduled/tooling integration. This directory owns the systemd declaration, Clover provider contract, runtime sync exclusions, Plannotator wrapper and operational design notes. Host-level convergence remains under `../../scripts/`.

## Dictionnaire STT

- [Recherche initiale](STT-DICTIONARY-RESEARCH.md) : limites Whisper et choix V1.
- [Contrat offline du dictionnaire](STT-DICTIONARY-CONTRACT.md) : API commune,
  ownership, chemins privés et frontières entre #849, #850, #851 et #846.
- [Déploiement contrôlé du plugin](STT-VOCABULARY-DEPLOYMENT.md) : bundle,
  check readonly, approbations install/enable/rollback et validation vocale.
- [Corpus de validation prévu](STT-VOCABULARY-CORPUS.json) : cas à enregistrer et
  comparer après accord ; pas des résultats STT.

Le composant offline ne vaut pas activation du plugin ni certification des backups.
