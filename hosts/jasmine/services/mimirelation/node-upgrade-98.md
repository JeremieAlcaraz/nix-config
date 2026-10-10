# Prérequis Node de #98 — préparation, pas déploiement

## Constat et choix

Le préflight natif #98 a réellement refusé avec `node_version_too_old`.
Aucun arrêt, snapshot, redémarrage ou migration n'a été effectué par ce préflight.
`runtime-versions.conf` déclarait **22.14.0** ; la version exécutée sur Jasmine
n'est pas renvoyée par ce refus et reste à observer explicitement, sans supposer
que la déclaration est une preuve du runtime.

Cible proposée : **Node 22.23.3**, patch de la même branche LTS, compatible avec
le minimum **22.23.1** du job #98. Pas de migration vers une autre majeure.

- Archive officielle : https://nodejs.org/dist/v22.23.3/node-v22.23.3-linux-x64.tar.xz
- SHA256 : `df450af89261115ef9f9e3830c3eeb2cc9213b63c720b1af623cb5dcbe2e02de`
- Source consultée : https://nodejs.org/dist/v22.23.3/SHASUMS256.txt
- Le checksum a été lu sur le site officiel via navigateur ; l'archive n'a
  **pas** été téléchargée/testée localement, ni sa signature PGP vérifiée.
- `runtime-versions.conf` est préparé avec ces deux valeurs. PocketBase 0.38.1
  et process-compose 1.116.0, avec son checksum existant, restent inchangés.

L'approbation « Ok go » porte sur **la préparation** proposée, pas sur un arrêt
ou un remplacement effectif du runtime. Le plan JSON est explicitement marqué
`prepared_not_executable` et ne doit jamais être interprété comme une autorisation.

## Ne pas utiliser l'installateur général

**Ne pas lancer `install-runtime.sh` pour cette opération.** Il lance APT,
installe/vérifie d'autres binaires, remplace Node via `rm -rf`, modifie les liens
globaux et exécute `npm ci`. Cela dépasse une mise à jour Node seule et supprime
la distribution précédente. Ne pas lancer non plus `apply.sh`, le provisioning,
un wrapper bash du bridge ou une commande SSH opaque.

La capacité #98 existante ne peut pas installer Node ; ses pins et ceux de #97
restent intacts. La capacité native séparée `mimirelation_node_rollout` est désormais
implémentée avec `node-rollout-98.py`, tests de panne et confirmation humaine fraîche.
Revue critique par le même assistant, **pas une revue indépendante**.

- Job Node : `d81ea6ddd82d4d51d02ae3497c342b5d9a1fa967258a51203b6a130fbaa7160c`.
- Helpers : job #98 immuable `dc152f55145273d9ab6f9e956cec1cde0aae403cef62c66bbfe82d6411260113`,
  chargé comme bibliothèque sans exécuter son activation ni hériter de son consentement.
- Graphe applicatif : `c7ad13b9ede307c182109753d560b446606d4fe33d5b8bb887020c8bb6a50631`.
- La planification JSON reste non exécutable ; l'exécution passe uniquement par
  le nouvel outil natif et sa confirmation fraîche. Pas de bridge depuis bash.

Aucune bascule Node n'a encore été exécutée à ce stade de la préparation.

## Contrat de la future capacité native

1. Préflight sans mutation : Jasmine/CT157, Linux x64, version Node réellement
   observée, propriétaire/modes/liens, profil sécurisé et identité du service,
   timer actif, aucune sauvegarde en cours, #98 toujours désactivée et aucune
   destination Node-upgrade déjà présente. Vérifier les sources capturées et
   l'inventaire réel des hooks/migrations avant tout arrêt ; ne pas démarrer
   l'application avec une source modifiée ou des hooks nouveaux non revus.
2. Présenter les pins du job, du graphe et de l'archive, la coupure prévue et
   le possible retour de l'activité normale du relay au redémarrage. Exiger une
   confirmation interactive fraîche ; publication/plan/reload ne valent pas consentement.
3. Télécharger en staging privé, vérifier le SHA avant extraction, refuser les
   traversées/liens sortant de la distribution. Vérifier architecture/version,
   `node`, `npm` et chemins des exécutables sans installer de dépendances.
   Préserver intégralement la distribution précédente ; aucun `rm -rf` de Node.
4. Suspendre le timer, revérifier l'absence de sauvegarde, arrêter l'application
   et prouver l'absence de handles et de listeners sur les quatre ports.
   Faire un snapshot arrêté et une restauration isolée validée avant la bascule.
   Capturer/fingerprinter données et comptes sans les exposer ni lire de credentials.
5. Sous verrou, basculer la distribution par renommages sur le même filesystem,
   sans retargeter les liens globaux. Persister des reçus avant/après chaque
   transition : deux renommages ne constituent pas une transaction atomique.
   Un crash entre eux doit être détecté, pas réparé automatiquement ni rejoué.
6. Prouver version exacte et empreintes inchangées **avant** redémarrage.
   Redémarrer le profil sécurisé identique avec les deux flags #98 toujours
   désactivés et les seuls hooks/migrations déjà approuvés. Aucun `npm ci`,
   migration, achat, envoi test, écriture métier ou changement de credential.
7. Vérifications read-only locales et navigateur HTTPS réel du propriétaire,
   sans soumettre un formulaire de production. Le timer reste suspendu jusqu'au
   postflight et au finish approuvé. L'activité normale du relay peut reprendre
   avec l'application : ne pas prétendre que les données resteront inchangées
   après ce démarrage.
8. Ensuite seulement, relancer le préflight #98 existant puis sa confirmation
   d'activation indépendante. Cette reprise n'hérite pas de l'approbation Node.

## Échecs et reprise

Après arrêt des writers : rester fermé et vérifier la contention réelle.
Si elle ne peut pas être prouvée, rapporter l'incertitude, pas un état sûr fictif.
Avant arrêt : laisser l'application en place et prouver la restauration du timer
si sa suspension a été tentée. Tout timeout de transport implique lecture d'état,
pas nouveau `activate`. Pas de rollback Node, restauration de données ou démarrage
ancien automatique — surtout après une reprise des writers. La distribution
conservée et le snapshot sont des ressources de récupération, pas un consentement.

## Validation de cette préparation

`python3 hosts/jasmine/services/mimirelation/node-upgrade-98.test.py`

Tests statiques uniquement : cohérence cible/checksum/configuration, maintien des
versions des autres binaires, plan non exécutable et limites de consentement.
Ils ne prouvent ni compatibilité runtime réelle, ni snapshot/restore distant.
Les tests du job couvrent liens/traversées TAR, ordre snapshot/restore avant swap,
échec de restauration sans swap, échec du deuxième renommage sans rejeu/rollback,
échec du staging sans arrêter l'application et conservation de l'ancien Node.
Les tests natifs couvrent pins, transport mocké fixe, filtrage de résultats, loader
officiel et refus sans UI/avec approbation déclinée. Les drafts #97 et changements
étrangers sont conservés.
