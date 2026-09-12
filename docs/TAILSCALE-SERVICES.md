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

### Migration de l'ancienne ACL globale

`ops/tailscale/allow-all-migration.json` décrit le remplacement conservateur de l'ACL historique `* -> *:*`. La première étape conserve volontairement :

- le trafic vers les devices membres et tagués ;
- l'accès via exit node et au subnet `192.0.2.10/24` ;
- l'accès actuel à chaque VIP live et à chacun de ses ports déclarés ;
- les ACL, grants, règles SSH et attributs existants ;
- une restriction spécifique uniquement pour `svc:mimiremind`.

Créer le plan privé hors du dépôt :

```bash
just ts-allow-all-migration-plan /tmp/tailscale-allow-all-plan.json
```

Le plan contient les policies complètes avant/après, leurs SHA-256, la liste observée des VIP et le commit Git attendu. Il est écrit en mode `0600`. Cette commande ne modifie pas la policy live. La revue doit confirmer que seules les sections `acls`, `grants` et `tests` changent, qu'une seule ACL `* -> *:*` disparaît et qu'aucun grant à source wildcard ne cible `svc:mimiremind`.

La matrice embarquée dans la policy vérifie les accès MimiRemind autorisés depuis Marigold, Jasmine et Aster, les refus depuis Anemone et Acacia, ainsi que des chemins SSH, subnet et Gitea préservés. Le port `svc:gitea:22`, utilisé par les remotes Git SSH, est conservé explicitement même s'il ne fait pas partie des endpoints HTTP annoncés du service. Le smoke exécute `git ls-remote` depuis Marigold. Anemone et Acacia sont deux hôtes `tag:newmachine` non déclarés comme consommateurs MimiRemind.

Après revue et approbation explicite de ce fichier exact, utiliser le cutover gardé :

```bash
just ts-allow-all-migration-cutover \
  /tmp/tailscale-allow-all-plan.json \
  APPLY-TAILNET-ACL-MIGRATION
```

Le cutover refuse un dépôt sale, un changement de commit, de config, de services ou de policy live depuis le plan. Il vérifie le checksum après application, puis exécute immédiatement la matrice live depuis Marigold, Aster, Jasmine, Anemone et Acacia. Si un smoke échoue, il restaure automatiquement la policy exacte capturée avant migration et vérifie son checksum.

L'apply bas niveau reste disponible pour diagnostic opérateur, mais ne réalise pas les smokes ni le rollback automatique :

```bash
just ts-allow-all-migration-apply \
  /tmp/tailscale-allow-all-plan.json \
  APPLY-TAILNET-ACL-MIGRATION
```

Rollback exact, seulement si la policy live correspond encore à l'état post-migration du plan :

```bash
just ts-allow-all-migration-rollback \
  /tmp/tailscale-allow-all-plan.json \
  ROLLBACK-TAILNET-ACL-MIGRATION
```

Le rollback restaure la policy complète capturée avant mutation et vérifie son checksum. Conserver le plan privé jusqu'à la fin de la période d'observation.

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

- Remove an unadvertised tombstoned VIP (dry-run, then exact confirmation):
  ```bash
  just ts-service-remove <service>
  just ts-service-remove <service> --apply --confirm REMOVE-TAILSCALE-SERVICE:<service>
  ```
  La suppression est refusée si le service est encore actif dans l'inventaire, sans entrée `removedServices`, ou toujours annoncé par un device.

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
