# Tailscale Services automation

Automatisation de la création et publication des services Tailscale (VIP + serve) depuis `infra`.

## Commande principale

```bash
cd ~/code/infra
just ts-service-add <service> <host> <port> [tag] [mode]
```

### Exemple

```bash
just ts-service-add immich poppy 2283
just ts-service-add matrix root@larkspur 8443 tag:newmachine https-insecure
just ts-service-add j12z-surrealist mimosa 8443 tag:newmachine tcp
```

## Ce que la commande fait automatiquement

1. Met à jour `ops/tailscale/services.json`
2. Synchronise la policy ACL (`autoApprovers.services` + `grants`) via API OAuth
3. Crée/met à jour le service VIP Tailscale `svc:<service>`
4. Configure `tailscale serve --service=...` sur l'host cible
5. Exécute `tailscale serve advertise ...` et affiche le status JSON

## Vérification

```bash
ssh <host> 'tailscale serve status --json'
```

## Commandes utiles

- Dry-run policy only:
  ```bash
  just ts-policy-sync
  ```

- Apply policy only:
  ```bash
  just ts-policy-sync --apply
  ```

- Ensure VIP service only:
  ```bash
  just ts-service-ensure <service> 443
  ```

- Configure serve on host only:
  ```bash
  just ts-serve <host> <service> <port> [mode]
  ```

Supported modes:

- `http`: Tailscale terminates TLS and proxies HTTP to `http://127.0.0.1:<port>`.
- `https-insecure`: Tailscale terminates TLS and proxies to a local HTTPS backend with a self-signed/internal certificate using `https+insecure://127.0.0.1:<port>`.
- `tls-terminated-tcp`: Tailscale terminates TLS and forwards the decrypted TCP stream to `127.0.0.1:<port>`.
- `tcp`: Tailscale forwards raw TCP without terminating TLS using `--tcp=443 tcp://127.0.0.1:<port>`; use this when the backend Caddy instance owns the public certificate and TLS boundary.

## Pré-requis

Secrets SOPS dans `secrets/common.yaml`:

- `tailscale_oauth_client_id`
- `tailscale_oauth_client_secret`
- `tailscale_tailnet`

Scripts de validation OAuth disponibles:

```bash
./scripts/tailscale/test-oauth-common.py
./scripts/tailscale/test-oauth-acl-write-noop.py
```
