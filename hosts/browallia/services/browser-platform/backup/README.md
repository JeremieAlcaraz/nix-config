# Browallia browser-platform recovery

Le backup est obligatoire mais pas encore configuré (`configured: false`). L'issue infra #813 doit livrer le dépôt Restic chiffré, le drain des leases, l'arrêt cohérent de Chrome, le snapshot, la rétention, le check et un restore isolé.

Le restore devra couvrir le profil `scraping`, `Local State`, le keyring requis et l'état durable du Broker, tout en excluant les contextes `e2e-clean`, caches, locks, sockets, downloads et credentials de backup.

Aucune activation de profil restauré ne doit écraser un profil actif sans approbation séparée.

La [migration du profil Mac](PROFILE-MIGRATION.md) documente la copie et l’activation réalisées le 29 octobre 2026, ainsi que les points de récupération ponctuels. Les scripts de récupération sont exécutés depuis le Mac ; ils ne remplacent pas la certification de #813. Le plan sans effet se lit avec `python3 recovery-point.py` ; les tests synthétiques se lancent avec `python3 test-recovery-point.py`.
