# MimiRelation sur Jasmine

Jasmine est le host personnel canonique de MimiRelation. Depuis infra#856, le runtime et le développement utilisent le même Git distant, harmonisé sous `/srv/mimirelation-dev` par infra#858, puis nommé `/srv/mimirelation-dev/mimirelation` selon la convention projet / projet.variante ([renommage](../mimirelation-dev/layout/README.md)). L’ancien miroir `/srv/mimirelation/repo` et le checkout Marigold sont conservés pour examen avant retrait ; les sessions Mutagen sont pausées.

## Frontières

| Élément | Chemin | Propriétaire | Durabilité |
|---|---|---|---|
| Checkout Git canonique | `/srv/mimirelation-dev/mimirelation` | root ; lecture seule pour le service | sauvegardé avec le workspace |
| Ancien miroir | `/srv/mimirelation/repo` | Mutagen / `mimirelation` | conservé pour rollback |
| Données PocketBase | `/var/lib/mimirelation/pb_data` | `mimirelation` | persistantes, backup requis |
| Métadonnées runtime | `/var/lib/mimirelation/runtime` | `mimirelation` | reconstructibles |
| Caches et dépendances | `/var/cache/mimirelation` | `mimirelation` | reconstructibles |

Le bootstrap de cette story crée uniquement l’utilisateur non-login et ces frontières vides. Il ne synchronise aucun code, n’installe aucun runtime, ne restaure aucune donnée et ne publie aucun service.

## Contrat de livraison

- infra #735 : profil Mutagen partagé Marigold → Jasmine et marqueur immuable, activés et validés ;
- infra #732 : Node.js, PocketBase, Process Compose, systemd, Vite HMR et checks runtime ;
- infra #733 : transfert du snapshot, Restic et restore isolé ;
- infra #734 : publication privée `svc:mimirelation` sur `https://host.tailnet.example`.

Le profil applicatif autoritatif est `process-compose.mimirelation.yml` dans le repository Relation. Vite, PocketBase et le relais mimiremind restent loopback-only. Le worker de capture AI reste sur Marigold.

Le relais mimiremind reçoit son URL et bearer token via `/etc/mimirelation/mimiremind.env`, root-owned `0600`, hors Git et hors miroir Mutagen. L’URL canonique est `https://host.tailnet.example` (`svc:mimiremind`) ; l’endpoint direct de Calendula n’est qu’un rollback temporaire. Installer ou remplacer ce fichier sans l’afficher :

```bash
MIMIREMIND_API_TOKEN="…" ./hosts/jasmine/services/mimirelation/install-mimiremind-credential.sh
```

Le runtime doit refuser de démarrer si ce credential manque. Process Compose supervise `mimiremind-relay` sur `127.0.0.1:8181` ; le navigateur utilise seulement le proxy same-origin `/reminder-api` et ne reçoit jamais le token ni l’URL distante. Voir [`../../../../docs/reference/mimiremind-consumers.md`](../../../../docs/reference/mimiremind-consumers.md) pour la matrice de certification.

Le smoke idempotent live utilise une outbox en mémoire depuis Jasmine : il ne modifie pas PocketBase, crée puis rejoue un rappel futur avec la même identité durable, vérifie une seule ligne `source=mimirelation`, puis l’annule systématiquement :

```bash
just mimirelation-mimiremind-smoke
```

## Commandes host

```bash
just host-provision jasmine
just host-apply jasmine
just host-check jasmine
```

Toutes les mutations sont explicitement confirmées. L’apply host ne doit jamais créer de session Mutagen, démarrer MimiRelation, restaurer `pb_data`, modifier Tailscale ou synchroniser Notion.

## Miroir repository-only historique

Le contrôleur est retiré depuis infra#856 ; ces commandes documentent le profil historique, pas une activation courante.

```bash
just mimirelation-sync-validate
just mimirelation-sync-apply
just mimirelation-sync-test
```

Le profil exclut notamment `.git`, `.env*`, secrets, dépendances, caches, `var`, `.bin`, `dist`, sorties de l’extension et tout `pb_data`. `pb_migrations` reste du code synchronisé, mais le miroir ne l’exécute jamais.
