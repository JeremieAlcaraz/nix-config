# Jasmine : correction DNS (2026-10-11)

Constat : client dhclient actif sur eth0, sans systemd-resolved ; `/etc/resolv.conf` utilisait le routeur 192.0.2.10 et le domaine lan. `getent ahostsv4 host.tailnet.example` échouait alors que `tailscale dns query` retournait 192.0.2.20. Le test fournisseur avait retourné ENOTFOUND. DHCP/Tailscale avaient des configurations DNS concurrentes ; l'auteur exact de la dernière écriture n'a pas été tracé.

Correction autorisée, exécutée après vérification de l'absence des directives : ajout unique du fragment `dns-dhclient.conf` à `/etc/dhcp/dhclient.conf`, puis `tailscale set --accept-dns=false` et `tailscale set --accept-dns=true`. Aucun changement d'adresse DHCP, route, credential, paquet, service applicatif ou donnée métier.

Sauvegardes conservées :
- `/var/backups/dhclient.conf.before-mimirelation-dns-20261011`
- `/var/backups/resolv.conf.before-mimirelation-dns-20261011`

Preuves : resolv.conf contient 192.0.2.20, fd7a:115c:a1e0::53 et le suffixe host.tailnet.example ; deux résolutions système successives de Clover retournent 192.0.2.20 ; mimirelation.service actif. Directives supersede présentes une fois, lignes 57–58. Pas de redémarrage ni renouvellement DHCP forcé : persistance configurée, pas de certification reboot/renouvellement.

Le contrôle curl avec format `HTTP %{http_code}\\n` a été bloqué avant exécution par le classificateur SSH du harness ; aucune réussite HTTPS/provider/UI ne doit en être déduite. Aucun diagnostic fournisseur historique ni livraison n'a été rejoué.

Reconstruction : appliquer une seule fois le fragment après installation Tailscale, puis vérifier la résolution système ; ne pas empiler les directives. Le DNS de cette machine dépend intentionnellement du client Tailscale actif. La configuration Proxmox n'a pas été modifiée ; vérifier l'effet d'un prochain démarrage avant de revendiquer une certification complète.

Rollback autorisé séparément : restaurer dhclient.conf depuis sa sauvegarde ; tenir compte de la gestion active Tailscale avant de restaurer resolv.conf. Ne pas désactiver Tailscale ou modifier ses routes/identités.

Référence : https://tailscale.com/docs/reference/linux-dns (conflit de réécriture entre dhclient et Tailscale sans gestionnaire DNS).
