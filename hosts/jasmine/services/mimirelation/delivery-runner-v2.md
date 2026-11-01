# Moteur de livraison v2 — état courant et contrat applicatif

Source neuve, séparée du runner v1 exécuté et des anciens jobs/reçus. **Correction locale, aucune exécution native ni activation sur Jasmine pendant sa préparation.** Invocation exclusivement via les outils natifs Pi ; jamais depuis bash/SSH pour contourner leur approbation. Le transport v2 épingle le SHA du runner et les utilities historiques #98.

## Contrat durable

- Target/service/ports/paths fixes Jasmine CT157, aucun host, shell, script arbitraire ou credential dans un plan.
- Observer read-only des flags/hashes/hooks/migrations/install metadata et key metadata uniquement ; invariants indépendants avant acceptation de toute baseline. Overrides systemd effectifs vérifiés ; pas seulement un scan d'un répertoire.
- Premier plan : adoption explicite de l'observation, validée à nouveau et approuvée avec ses pins. Ensuite CAS d'un `head.json` root-owned, contenant l'état de la dernière livraison complète et les identités complètes antérieures (limite 1000).
- Un changement de flag par plan, acceptance fictive obligatoire pour ON. Contrat fixe applicatif `scripts/delivery-provider-acceptance.mjs`, pas de registry infra pour les schémas de tools d'une issue. Graphe app capturé root-owned avant exécution du probe, dépendances existantes seulement.
- No npm/APT, migration, rotation de clé ou écriture métier de test. Le lock/package/profil observé et les migrations installées bornent la compatibilité, indépendamment du vieux graphe #100. Un changement de ces limites nécessite une opération distincte, jamais une adoption silencieuse après head.
- Timer/app stop + no writers + stopped snapshot + isolated restore avant stage/flags. Fichiers préservés et fingerprints revérifiés. `pending_browser`, puis preuve propriétaire HTTPS réelle pour finish. Journal `finishing` avant timer et head atomique avec fsync après reçu complet. Head manquant malgré completion ⇒ unknown/status-only.
- Rollback de configuration exacte de départ, jamais restore DB live ; clés/migrations/hooks/source contrôlés avant restart du rollback. Incertitude ou défaut de reprise ⇒ confinement/unknown, pas de réparation ni nouveau apply automatique.

## Vérification

```sh
# Offline uniquement ; fichiers et SQLite fictifs, host/process/probe/restore mockés.
python3 hosts/jasmine/services/mimirelation/delivery-runner-v2.test.py
python3 hosts/jasmine/services/mimirelation/delivery-runner-v1.test.py
```

19 tests v2 dont quatre livraisons successives sans changement du moteur, plusieurs flags, ancien stage de nettoyage différent, source/profil drift, provider, index/rules, snapshot, clé changée pendant stop, finalisation/browser, pertes receipt/head et statut historique. 17 tests v1 conservés, avec sources/baseline uniquement fictives pour ne plus dépendre du workspace HMR courant. Runner v1 et manifests/pins réels restent inchangés.

Aucune de ces fixtures ne certifie un backup/restore/provider réel ou les permissions du host. Le premier usage natif doit encore l'établir. Guide opérationnel et consentement : `~/code/agents/harness/pi/extensions/pi-mimirelation-rollout/delivery-v2.md`. Les ressources Pi demandent un chargement unique séparément autorisé ; les plans ultérieurs restent des fichiers lus frais.
