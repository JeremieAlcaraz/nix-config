# Browallia

Browallia est la VM Proxmox dédiée à la plateforme navigateur distante partagée.

## Identité validée

| Propriété | Valeur |
| --- | --- |
| Hyperviseur | `daisy` |
| VMID | `161` |
| Stockage | `local-zfs` |
| OS cible | Debian 12 |
| CPU | 4 vCPU, modèle `host` |
| Mémoire | 8192 Mio |
| Disque | 64 Gio |
| Environnement | production privée |
| Tailscale | `host.tailnet.example` |

Le placement a été choisi le 24 septembre 2026 après vérification read-only du cluster : Daisy disposait de 16 cœurs, d'environ 18,5 Gio de RAM libre et d'environ 790 Gio sur `local-zfs`. Le contrôle croisé Proxmox + Git a écarté `102`, encore réservé par Whitelily (`retired`), puis confirmé `161` libre dans les deux sources et cohérent avec la séquence Daisy 155–160.

## Responsabilité

Browallia doit héberger :

- Chrome graphique persistant ;
- KasmVNC ;
- le Browser Broker ;
- Agent Browser sur CDP loopback-only ;
- le profil authentifié `scraping` ;
- les contextes temporaires `e2e-clean` ;
- le backup Restic du profil et du keyring ;
- le profil gogcli professionnel pour les agents du compte `jeremie` ([installation et restauration](./services/gogcli/README.md)).

Architecture canonique : [`../../docs/architecture/shared-browser-automation-platform.md`](../../docs/architecture/shared-browser-automation-platform.md).

## État actuel

`metadata.lifecycle: active` indique que la VM existe et que sa base Debian est joignable. Le 24 septembre 2026, le provisioning initial a certifié :

- VMID `161` en fonctionnement sur Daisy ;
- 4 vCPU, 8192 Mio de RAM et disque `local-zfs` de 64 Gio ;
- Debian 12, cloud-init terminé et QEMU Guest Agent actif ;
- utilisateur `jeremie`, mot de passe verrouillé et clé SSH publique vérifiée ;
- Tailscale `1.102.4`, identité OAuth persistante `host.tailnet.example` ;
- tag de machine `tag:newmachine`, expiration de clé désactivée et Tailscale SSH activé ;
- IP Tailscale initiale `192.0.2.20`.

La GUI persistante est active depuis infra #804 : Xfce 4.18, GNOME keyring, Chrome Stable et KasmVNC 1.5.0 redémarrent automatiquement avec la VM.

Depuis infra #805/#810, le Browser Broker Node 22 est actif sur `127.0.0.1:7333` avec une API authentifiée qui n'annonce encore aucune capacité de contrôle. La GUI est disponible sur `https://host.tailnet.example` et l'API sur `https://host.tailnet.example`. Les deux services utilisent TLS tailnet, des ACL déclaratives et leur authentification applicative propre. CDP reste strictement loopback-only sur `127.0.0.1:9222`. Le backup et les capacités de contrôle demeurent des étapes séparées.

## Configuration Tailscale déterministe

La configuration administrative utilise les credentials OAuth SOPS existants et cible toujours l'ID stable du device :

```bash
python3 scripts/tailscale/ts-device-find.py --hostname browallia
python3 scripts/tailscale/ts-device-configure.py \
  --device-id 5377112327865457 \
  --expect-hostname browallia \
  --name browallia \
  --tag tag:newmachine \
  --disable-key-expiry                 # dry-run par défaut
```

Ajouter `--apply` uniquement après revue du dry-run. L'outil vérifie le hostname avant mutation puis contrôle le nom, le jeu complet de tags et l'expiration après mutation.

## Commandes sûres

```bash
just host-provision browallia        # dry-run reproductible, jamais de remplacement implicite
just host-apply browallia            # dry-run de la convergence de base
just host-check browallia            # identité, ressources, Tailscale, services et failed units
```

Les modes `apply` exigent respectivement `BROWALLIA_CONFIRM=provision-browallia-vmid-161` et `BROWALLIA_CONFIRM=apply-browallia-base`.

Voir [`runbook.md`](./runbook.md).
