# Utiliser et diagnostiquer le cache binaire Nix de Magnolia

Magnolia construit les closures NixOS et les expose via `nix-serve` ; les machines configurées comme clientes peuvent les substituer avant leur switch. Le [guide de déploiement](nix-deployment.md) décrit l’ordre des opérations. Ce document décrit la configuration versionnée, pas une vérification de l’état du service en direct.

## Sources de vérité

- [`hosts/magnolia/configuration.nix`](../../hosts/magnolia/configuration.nix) importe [`nix/modules/home-manager/nix-serve.nix`](../../nix/modules/home-manager/nix-serve.nix).
- Ce module active `nix-serve`, écoute sur le port 5000 et indique le chemin local de la clé de signature. La valeur de la clé privée ne doit pas figurer dans la documentation ou Git.
- Les substituters et clés publiques des clients sont déclarés dans leur configuration Nix, notamment [`nix/modules/home-manager/base.nix`](../../nix/modules/home-manager/base.nix) et [`hosts/mimosa/configuration.nix`](../../hosts/mimosa/configuration.nix). Vérifier la configuration effective de la cible plutôt que supposer que tous les hosts sont identiques.

## Diagnostic

Si une cible reconstruit au lieu de substituer, vérifier dans cet ordre :

1. La closure correspondant à la même révision a bien été construite sur Magnolia.
2. `nix-serve` fonctionne sur Magnolia et la cible peut joindre son endpoint configuré.
3. La configuration effective de la cible contient le substituter et la clé publique de confiance attendus.
4. Les journaux de build de la cible indiquent quels chemins sont téléchargés ou reconstruits.

Ne pas régénérer la clé de signature ni modifier les substituters comme simple test : une modification de clé demande de coordonner le serveur, les clients et la sauvegarde de la clé. Pour la reconstruction de Magnolia, consulter son [runbook](../../hosts/magnolia/runbook.md). L’ancien guide de mise en place est conservé dans l’historique Git.
