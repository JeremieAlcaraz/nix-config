# Tailscale Services automation

Automatisation de la création et publication des services Tailscale (VIP + serve) depuis `infra`.

## Commande principale

```bash
cd ~/code/infra
just ts-service-add <service> <host> <port> [tag] [mode] [transport]
```

### Exemple

```bash
just ts-service-add immich poppy 2283
just ts-service-add matrix root@larkspur 8443 tag:newmachine https-insecure
just ts-service-add j12z-surrealist mimosa 8443 tag:newmachine tcp
just ts-service-add mimiremind root@calendula 8787 tag:newmachine http tailscale-ssh
```

## Contrôle d'accès par service

Sans `accessSources`, le synchroniseur conserve le comportement historique : il crée un grant `autogroup:members` uniquement lorsqu'aucun grant existant ne couvre déjà le service et son port Serve.

Pour un service à accès restreint, déclarer explicitement ses sources dans `ops/tailscale/services.json` avant l'application :

```json
{
  "name": "example-private-api",
  "host": "root@example-host",
  "port": 8787,
  "autoApproveTag": "tag:newmachine",
  "accessSources": ["192.0.2.20", "192.0.2.20"]
}
```

Le synchroniseur converge alors le grant exact vers `svc:<name>` et refuse un grant non géré qui chevauche ce service et son port. Il échoue également si la policy contient encore une ACL historique `* -> *:*` : les règles Tailscale sont cumulatives et ce grant large annulerait en pratique la restriction. La migration d'une telle ACL globale doit rester un changement tailnet-wide séparé, testé et explicitement approuvé.

Les adresses source représentent des identités de devices Tailscale : lors du remplacement d'un device, mettre à jour l'inventaire et revoir le dry-run plutôt que d'élargir le grant.

La commande `ts-service-add` préserve toujours un `accessSources` déjà déclaré lors d'une republication.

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

Toute application de policy, création de VIP ou modification Serve doit être précédée d'un dry-run et de l'approbation opérationnelle correspondante. La déclaration Git seule ne publie pas le service.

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
