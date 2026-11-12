# Revue documentaire des modèles de code

Revue des workloads initialement marqués `unknown`. Les liens décrivent le mode de livraison ou le rôle du host. `deployed` signifie qu'aucun workspace de développement sur ce host n'a été identifié dans les documents consultés ; cela n'affirme pas où le dépôt source est développé. Les constats sont déclaratifs et historiques, pas une vérification runtime. L'éligibilité d'une application à une future migration vers `remote` reste à évaluer séparément.

| Host / workload | Classement | Élément consulté |
| --- | --- | --- |
| anemone/mimifit | deployed | [README host : releases et build web](../../hosts/anemone/README.md) |
| anemone/pi-telegram-channel | deployed | [service : release épinglée](../../hosts/anemone/services/pi-telegram-channel/README.md) |
| anemone/tailscale-service-host | deployed | [runbook : unité de réconciliation](../../hosts/anemone/runbook.md) |
| aster/ai-worker | deployed | [worker installé, workspaces jetables](../../hosts/aster/services/ai-worker/README.md) |
| azalea/content | deployed | [releases documentées, host retiré](../../hosts/azalea/services/content/README.md) |
| bellflower/matrix-gmessages | deployed | [services Matrix installés](../../hosts/bellflower/services/matrix-gmessages/README.md) |
| browallia/browser-platform | deployed | [runtime navigateur et broker](../../hosts/browallia/services/browser-platform/README.md) |
| browallia/gogcli | deployed | [installation d'une archive sur le host](../../hosts/browallia/services/gogcli/README.md) |
| calendula/mimiremind | deployed | [binaire de release épinglé](../../hosts/calendula/services/mimiremind/README.md) |
| camellia/j12z-admin | deployed | [build et upload de releases](../../hosts/camellia/README.md) |
| carnation/matrix-instagram | deployed | [bridge Matrix installé](../../hosts/carnation/services/matrix-instagram/README.md) |
| clover/cliproxyapi | deployed | [binaire et provenance épinglés](../../hosts/clover/services/cliproxyapi/release.json) |
| dahlia/imagia | deployed | [source épinglée et redéploiement](../../hosts/dahlia/services/imagia/README.md) |
| dandelion/gitea | deployed | [déclaration du service Gitea](../../hosts/dandelion/services/gitea/README.md) |
| freesia/dashboard | deployed | [image de release épinglée](../../hosts/freesia/services/dashboard/README.md) |
| fuchsia/matrix-meta | deployed | [bridge Matrix installé](../../hosts/fuchsia/services/matrix-meta/README.md) |
| gardenia/twenty | deployed | [images Twenty et runtime](../../hosts/gardenia/services/twenty/README.md) |
| hawthorn/public-gateway | deployed | [service NixOS](../../hosts/hawthorn/services/public-gateway/README.md) |
| hyacinth/hermes-gateway | sync | [source copiée depuis Marigold, sans Git sur la copie](../../hosts/hyacinth/README.md) ; [script rsync](../../hosts/hyacinth/scripts/sync-runtime.sh) |
| hyacinth/plannotator-inbox | deployed | [binaire existant et unités installées](../../hosts/hyacinth/services/plannotator-inbox/README.md) |
| larkspur/matrix-core | deployed | [services Matrix installés](../../hosts/larkspur/services/matrix-core/README.md) |
| larkspur/message-index | deployed | [code maintenu dans le dépôt Matrix et installé](../../hosts/larkspur/services/message-index/README.md) |
| lavender/android-builder | deployed | [outil de build, développement interactif sur Marigold](../../hosts/lavender/services/android-builder/README.md) |
| lily/documents | deployed | [source épinglée et redéploiement](../../hosts/lily/services/documents/README.md) |
| lotus/garage | deployed | [image Garage](../../hosts/lotus/services/garage/README.md) |
| magnolia/nix-cache | deployed | [service déclaré dans NixOS](../../hosts/magnolia/services/nix-cache/README.md) |
| mimosa/j12zdotcom | deployed | [services NixOS et releases](../../hosts/mimosa/services/j12zdotcom/README.md) |
| myosotis/monitoring | deployed | [déclaration du monitoring NixOS](../../hosts/myosotis/services/monitoring/README.md) |
| peony/brand | deployed | [source épinglée et runtime](../../hosts/peony/services/brand/README.md) |
| petunia/mimimacro | deployed | [binaire immuable et déploiement](../../hosts/petunia/services/mimimacro/README.md) |
| primrose/cal-worker | deployed | [binaire Go et déploiement](../../hosts/primrose/services/cal-worker/README.md) |
| tulip/gitea-large-runner | deployed | [binaire runner installé](../../hosts/tulip/services/gitea-large-runner/README.md) |
| violet/memos | deployed | [image épinglée](../../hosts/violet/services/memos/README.md) |
| zinnia/inspiration | deployed | [source épinglée et redéploiement](../../hosts/zinnia/services/inspiration/README.md) |

## Cas restant à préciser

- `orchid/android-automation` : [appareil Android administré extérieurement](../../hosts/orchid/services/android-automation/README.md), classé `deployed` car aucun workspace de développement sur Orchid n'a été identifié. Cela ne préjuge pas du lieu de développement du fork Android.
- `snowdrop/dotfiles-sandbox` : [sandbox à configuration externe](../../hosts/snowdrop/services/dotfiles-sandbox/README.md) ; pas assez d'éléments sur son mode de travail actuel.
- `aster/pi-dev-pilot` : Aster est un host durable. Le [contrat du pilote](../../hosts/aster/services/pi-dev-pilot/README.md) décrit son checkout comme reconstructible et non sauvegardé ; il existe toujours et la convergence ne le supprime pas. Ce document historique désigne Marigold comme source autoritative, avant la migration ultérieure de MimiRelation vers Jasmine : cette indication n'est plus actuelle. Le modèle reste `unknown` car les catégories ne distinguent pas encore clairement un workspace distant de test d'un workspace distant canonique.
