# Modèles de code des workloads

Chaque workload déclare `spec.workloads[].code_source` dans l'inventaire de son host. La clé résume le rapport connu entre ce host et le code du workload : workspace de développement, copie synchronisée ou service installé. Elle ne décrit ni l'ensemble des lieux de développement ni toute la chaîne d'installation. Un même host peut avoir plusieurs modèles. La présence d'une copie `sync` ne prouve pas où les modifications sont faites ; `deployed` signifie seulement qu'aucun workspace associé n'a été identifié sur ce host lors de la revue.

| Valeur | Signification |
| --- | --- |
| `remote` | Workspace de développement et checkout de référence sur le host, utilisables à distance. Modèle cible par défaut pour les nouveaux workspaces de développement. |
| `mutagen` | Édition sur le poste de développement et copie du code vers le host par Mutagen. |
| `sync` | Copie de code depuis une autre machine par un outil autre que Mutagen, par exemple `rsync` pour Hermes sur Hyacinth ; ne déduit pas à elle seule le lieu de développement. |
| `local` | Développement directement sur le host, sans provenir d'un miroir Mutagen. |
| `deployed` | Service installé pour lequel aucun workspace de développement n'est applicable ou identifié, par exemple un contrôleur local. |
| `unknown` | Modèle non vérifié ; aucune conclusion sur le mode de développement. |

La [matrice de tous les hosts](../../hosts/code-sources.md) est générée par `just fleet-index-generate` depuis les inventaires. Elle inclut aussi les machines sans workload déclaré. Les valeurs sont des déclarations Git, pas une certification de l'état réel. Les valeurs `unknown` demandent une revue avant toute décision de migration. Les éléments justificatifs de la revue initiale sont dans [code-source-audit.md](../history/audits/2026-11-12-code-source-models.md). Un contrôleur Mutagen déclaré sur Marigold décrit le contrôleur lui-même ; le workload cible décrit son modèle de code.

## État du modèle cible

Le pilote MimiRelation sur Jasmine utilise un checkout Git sur Jasmine ; le runtime et le workspace le partagent. L'accès Git et la lecture API Gitea ont été vérifiés dans le cadre de #879. L'outillage reste spécifique à Jasmine : l'extraction réutilisable est prévue par #862, son intégration au socle Pi par #863 et son application à MimiCompo/Begonia par #873. Les critères de l'epic et la validation du pilote restent à terminer. Les commandes de création ci-dessous ne configurent pas automatiquement un workspace complet.

## Préparer une déclaration de host

`just lxc-host-new <host> <workload> <port>` prépare un plan de création et propose `remote` comme modèle cible. Le scaffold génère une déclaration et des scripts incomplets à adapter ; il ne provisionne pas la machine. Vérifier et corriger `code_source` selon le cas, notamment pour un service installé sans workspace. Pour choisir une autre valeur à la génération, le script accepte explicitement `--code-source`, par exemple :

```bash
./ops/proxmox/lxc-app-host/scaffold.sh --host exemple --workload app --ctid 200 --hypervisor daisy --port 8080 --code-source deployed --mode dry-run
```

Pour obtenir le plan avec un modèle explicite :

```bash
just lxc-host-new-model <host> <workload> <port> deployed
```

Le planificateur `ops/proxmox/lxc-app-host/plan-new-host.py` accepte également `--code-source`. Les modes `remote`, `mutagen`, `sync`, `local`, `deployed` et `unknown` décrivent la déclaration : ils n'installent pas les outils correspondants. Suivre le parcours `just lxc-host-new` et les procédures du dépôt avant tout provisioning.

## Migrer depuis Mutagen

Pour chaque workload concerné, vérifier le modèle observé, préparer le checkout et les accès autonomes sur le host, valider le runtime et les sauvegardes, puis organiser séparément la bascule et le retour arrière. Mettre à jour `code_source` après la bascule vérifiée et régénérer les index. La simple modification de l'inventaire ne migre aucun code ni service.
