# Node #98 — tentative corrigée indépendante, Python3.11.2

## Diagnostic réel et consentement

Premier préflight : Node **22.14.0** réellement observé. La première activation,
approuvée séparément, a refusé **avant l'arrêt des writers** :
`refused_before_writer_stop`, `applicationStopIssued=false`,
`snapshotValidated=false`, `node_upgrade_failed`. Status a confirmé ce reçu.
Application non arrêtée ; reprise du timer vérifiée. Pas de rejeu.

Diagnostic natif read-only, approuvé séparément : Python **3.11.2**,
`tarFilterSupported=false`, `tarDataFilterSupported=false`, archive **31 001 304**
octets, checksum officiel conforme, extraction créée mais aucun Node extrait,
aucune distribution staged/précédente, installation existante présente.
La documentation officielle confirme que les filtres TAR ont été ajoutés en
Python3.12 (certaines anciennes branches peuvent recevoir des backports) :
https://docs.python.org/3/library/tarfile.html#extraction-filters
Ce contrôle de fonctionnalités, pas la seule version, établit l'incompatibilité.

L'implémentation originale d81 est maintenant **status-only** dans Pi et reste
inchangée avec ses artifacts/reçu. La nouvelle tentative réutilise uniquement son
code épinglé comme bibliothèque, **jamais son consentement**. Confirmation native
fraîche obligatoire pour activate/finish ; pas de bridge exécuté depuis bash.

## Nouveau graphe/pins

- Nouveau job `node-rollout-98-v2.py` :
  `7c6dbe36c3a3da9150320e744e3cd954fa7c09e4304eb54dec0629614d2d62f4`.
- Implémentation originale immuable :
  `d81ea6ddd82d4d51d02ae3497c342b5d9a1fa967258a51203b6a130fbaa7160c`.
- Helpers #98 immuables :
  `dc152f55145273d9ab6f9e956cec1cde0aae403cef62c66bbfe82d6411260113`.
- Graphe applicatif :
  `c7ad13b9ede307c182109753d560b446606d4fe33d5b8bb887020c8bb6a50631`.
- Archive Node22.23.3 :
  `df450af89261115ef9f9e3830c3eeb2cc9213b63c720b1af623cb5dcbe2e02de`.

Nouveau tool `mimirelation_node_upgrade`. Work/receipt :
`/var/lib/mimirelation-node-rollout/98-node-22.23.3-v2`.
Stage dédié : `/opt/infra/mimirelation/node-staged-98-v2`.
Ancien Node conservé après swap : `/opt/infra/mimirelation/node-before-98`.
Original Work, archive et extraction vide ne sont ni modifiés ni supprimés.

## Correction et sécurités conservées

Copier uniquement l'archive originale privée puis vérifier à nouveau son checksum.
Valider **tous** les membres avant écriture : limite de taille/nombre, chemins
canoniques sous le seul préfixe, aucune traversée, type spécial/hardlink, doublon,
bit dangereux ou membre traversant un lien. Extraction explicite des octets de
fichiers via `extractfile`, modes limités et UID/GID/timestamps d'archive ignorés.
Créer les liens internes seulement à la fin. **Aucun** `extractall` ni downgrade
vers une extraction pleinement confiante faute de filtre. Vérifier distribution,
liens résolus, Node/npm et source/config/inventaire avant toute coupure.

La preuve exacte de refus original pré-stop + extraction encore vide est exigée
au nouveau préflight. Installation ancienne présente et destinations neuves
absentes ; verrou partagé avec #98. Les protections d81 restent utilisées :
snapshot arrêté/restauration isolée avant swap journalisé, fingerprints avant
redémarrage, ancien Node conservé, intégrité persistée, même profil sécurisé et
#98 désactivée, pas d'APT/npm ci/migration/credential/test métier, contention
vérifiée ou incertitude explicite, aucun rollback/restauration/rejeu automatique.
Activité normale du relay possible au redémarrage. Timer suspendu jusqu'au
postflight HTTPS réel du propriétaire et finish approuvé. #98 reste une activation
indépendante avec sa propre confirmation.

## Tests / état

4 nouveaux tests Python : SHA d81 immuable/destinations distinctes, extraction
sans `extractall` même simulé incompatible, prévalidation avant toute écriture,
refus d'un ancien reçu sans preuve pré-stop. 3 nouveaux tests natifs : pins,
transport mocké fixe sans credential et UI fraîche/no-UI/refus, original Node/#97
status-only. Régressions du pipeline d81 et #98 conservées. Revue critique par le
même assistant, pas une revue indépendante ; pas une preuve de déploiement.
Un premier test de lien sur macOS a échoué à cause de `/var` ->`/private/var` dans
le fixture ; assertion corrigée avec résolution symétrique, pas un changement
au job ni un résultat maquillé. Le nouveau job n'est pas encore exécuté à cette
publication. Après chargement vérifié : preflight, approbation activate, HTTPS,
approbation finish, puis reprise #98 seulement.
