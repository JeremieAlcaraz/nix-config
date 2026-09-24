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
- le backup Restic du profil et du keyring.

Architecture canonique : [`../../docs/architecture/shared-browser-automation-platform.md`](../../docs/architecture/shared-browser-automation-platform.md).

## État actuel

`metadata.lifecycle: missing` indique que la déclaration existe mais que la VM n'a pas encore été créée. Les scripts issus du scaffold restent volontairement fail-closed jusqu'à leur implémentation dans l'issue infra #803.

Aucune création Proxmox, identité Tailscale, entrée Notion ou configuration de backup n'est réalisée par cette déclaration.

## Commandes sûres

```bash
just host-provision browallia        # dry-run ; apply refusé tant que #803 n'est pas livré
just host-apply browallia            # dry-run ; apply refusé tant que #803/#804 ne sont pas livrés
just host-check browallia            # sera implémenté avant activation
```

Voir [`runbook.md`](./runbook.md).
