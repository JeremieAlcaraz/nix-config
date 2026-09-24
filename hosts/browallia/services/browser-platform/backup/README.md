# Browallia browser-platform recovery

Le backup est obligatoire mais pas encore configuré (`configured: false`). L'issue infra #813 doit livrer le dépôt Restic chiffré, le drain des leases, l'arrêt cohérent de Chrome, le snapshot, la rétention, le check et un restore isolé.

Le restore devra couvrir le profil `scraping`, `Local State`, le keyring requis et l'état durable du Broker, tout en excluant les contextes `e2e-clean`, caches, locks, sockets, downloads et credentials de backup.

Aucune activation de profil restauré ne doit écraser un profil actif sans approbation séparée.
