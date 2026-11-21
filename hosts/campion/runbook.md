# Exploitation de Campion

1. Avant le premier provisioning, relire `just lxc-host-new campion tsidp 443 162`
   et réconcilier le nom dans Notion Machines. Publier la déclaration, puis
   obtenir l'accord explicite de création du CT.
2. Générer une clé Tailscale à usage unique pour **un appareil persistant** via
   le workflow de création durable d'Infra ; la transmettre par fichier protégé
   avec `LXC_TAILSCALE_AUTHKEY_FILE=… just host-provision campion apply`.
   Vérifier le placement et l'accès Tailscale SSH avec `just host-check campion`.
   Une erreur ou un timeout ne vaut pas annulation : inspecter le CT et
   l'identité avant toute reprise. Supprimer la copie temporaire de la clé.
3. Dans une opération distincte, exécuter `just host-apply campion dry-run`,
   puis `just host-apply campion apply` après accord. Cela installe la version
   épinglée et l'unité inactive, sans démarrer le service, sans enrôler l'issuer
   ni modifier Crocus. Contrôler l'état via `systemctl status campion-tsidp`.
4. Suivre le [runbook du service](services/tsidp/README.md) pour la politique
   tailnet, l'enrôlement de `crocus-idp` et la reconstruction. Pour la connexion
   et le retour arrière du realm : [runbook Crocus](../crocus/runbook.md).

Le check hôte est en lecture seule. La création de la page Notion, la mise en
service Tailscale/OIDC, les restaurations et la destruction du CT sont des
opérations distinctes. Ne jamais promettre une restauration avant la recette.
