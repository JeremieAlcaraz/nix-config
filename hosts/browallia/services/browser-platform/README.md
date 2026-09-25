# Browser platform on Browallia

Cette capacité regroupe Chrome graphique, KasmVNC, Browser Broker et Agent Browser.

## Ports internes réservés

- `7333/tcp` : API loopback du Browser Broker, publiée par `svc:browser-broker` ;
- `8443/tcp` : frontend KasmVNC, publié par `svc:browser`.

CDP n'est pas déclaré comme port de workload : il doit rester strictement loopback-only.

## Données persistantes

```text
/var/lib/browser-broker
/var/lib/browser-platform/profiles/scraping
```

Les contextes `e2e-clean`, caches, downloads et artefacts temporaires ne sont pas des données persistantes.

## Ownership

- Browallia possède le runtime navigateur et son recovery.
- MimiMacro possède recettes, bindings et routage.
- Pi conserve l'outil `agent_browser` et utilise le transport distant.
- Les applications destinataires conservent leur validation et leurs données canoniques.

La GUI persistante livrée dans infra #804 se trouve dans [`gui/`](./gui/) : Xfce, GNOME keyring, Chrome Stable et KasmVNC sont supervisés par `browser-gui.service`.

Le runtime [`broker/`](./broker/) déploie le contrat HTTP deny-by-default de `browser-broker` sur `127.0.0.1:7333`. La publication [`publication/`](./publication/) expose la GUI sur `https://host.tailnet.example` et l'API sur `https://host.tailnet.example` avec TLS tailnet, ACLs minimales et authentifications applicatives indépendantes.

KasmVNC, Broker et CDP restent respectivement loopback-only sur `8443`, `7333` et `9222`. Les leases, l'adaptateur Agent Browser et le backup restent dans les issues infra suivantes.
