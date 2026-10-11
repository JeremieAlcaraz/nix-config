# Activation bornée de la suppression revue — 2026-10-11

Nouvelle opération manuelle autorisée par Jérémie (« Ok vas y puis supprim »),
liée au commit applicatif `bc15d48`. Ce n'est pas une exécution du runner natif
v1, ni un rejeu/modification des jobs, sources, stages ou reçus historiques.
Le v1 refuse les changements de profil/package déjà autorisés pour #106/#107 ;
il ne sera ni contourné, repinné, invoqué via bash, ni lancé pour fabriquer un refus.

Le manifeste adjacent définit la cible et les hashes. Opérations uniquement par
commandes SSH littérales examinables (systemctl, install, cp, chmod, printf,
sha256sum, tar, curl), sans script remote opaque, helper renommé, shell injecté,
lecture de credential ni modification des protections Android/PocketBase.

## Ordre et arrêts

1. Vérifier app/timer actifs, backup inactive, configuration actuelle, concordance
   des fichiers source et du préparateur de backup avec les hashes du manifeste.
   Inventaire privé propriétaire frais : 67 contacts / 36 éléments, périmètre
   autorisé 66 / 35 ; contact conservé strictement inchangé.
2. Réserver un **nouveau** répertoire root-owned 0710, groupe mimirelation, après
   constat de son absence ; conserver la configuration précédente en root:root
   0600. Journaliser `preparing`. Les stages précédents restent intacts.
3. Arrêter le timer et lancer une seule fois le service restic existant. Son
   préparateur vérifié arrête l'app, crée le snapshot complet, exécute le
   validateur/restauration isolée, redémarre, puis remet la source à restic.
   Exiger Result=success/ExecMainStatus=0. Copier l'archive validée dans le nouveau
   répertoire privé, vérifier SHA/gzip, conserver la sauvegarde précédente.
4. Arrêter l'app. Vérifier inactive, pas de backup ni writer/listener. Comparer
   le hash du data.db stoppé avec celui de l'archive validée. Une divergence
   physique suspend la bascule : comparer en lecture seule les exports JSON
   complets et triés de people/timeline_items/reminder_deliveries,
   relation_proposals/relation_operations, _collections et _migrations.
   Aucun contenu brut dans les logs : seulement leur SHA256 commun. Une divergence
   logique => **arrêt, aucune bascule/suppression**, pas de nouvelle sauvegarde
   automatique. Ne jamais restaurer la DB live automatiquement.
   Constat réel : hashes physiques différents après le restart du préparateur,
   mais les sept exports JSON ont exactement le même hash
   `7b4dbe76ac092369005a665e76cfb7eed1a5c4344c7830af3a2777be5ab82b76`.
   Pas d'attribution de la différence physique à une table/écriture particulière.
5. Copier les trois hooks depuis les sources vérifiées : repository.cjs,
   relation-actions.pb.js, domain.cjs. Stage root:mimirelation 0750, fichiers0640.
   Vérifier leurs hashes après copie. Ne pas installer de dépendance/migration.
6. Modifier seulement POCKETBASE_HOOKS_DIR dans delivery.env (flags identiques,
   root:root0600), puis démarrer le même service sécurisé/HMR. Recontrôler
   hashes sources/stage, service, santé et deny/CSRF. Aucun changement de clé.
7. Véritable postflight HTTPS propriétaire : données existantes intactes puis
   nouvelle proposition canonique sur les IDs exacts et la version revue. Cette
   proposition est le premier effet métier séparé du déploiement. Réafficher
   comptes, hash de conservation, périmètre et backup avant toute confirmation.
8. Avec l'accord humain explicite déjà donné pour ce périmètre, confirmation
   **une seule fois** par le contrôleur canonique. Toute réponse perdue => statut
   de la proposition/ledger indépendant, jamais nouveau DELETE/ID/rejeu.
9. Constater 1 contact / 1 timeline, exports du contact et de son élément inchangés,
   historique des propositions/opérations retenu ; redémarrer le timer et vérifier
   app/timer actifs. Journaliser le résultat réel seulement après ces preuves.

Sur anomalie, conserver le journal/snapshot et diagnostiquer l'état. Après une
bascule dont l'effet est incertain, statut seulement. Une récupération de
configuration doit garder les anciens hooks et ne jamais annuler les données
par restore implicite. Aucune certification n'est présumée par cette préparation.

## Validation applicative préalable

`npm run actions:test` : 44 PASS ; capture : 7 PASS ; build PASS.
Suppression fictive 66 personnes / 35 éléments atomique, contact/élément conservés,
CAS/stale, modèle/consentement forgé/direct DELETE refusés, concurrence, rollback
et photo, échec ledger, réponse perdue et réconciliation après restart vérifiés.
