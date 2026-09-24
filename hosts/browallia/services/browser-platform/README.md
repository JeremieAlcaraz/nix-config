# Browser platform on Browallia

Cette capacité regroupe Chrome graphique, KasmVNC, Browser Broker et Agent Browser.

## Ports internes réservés

- `7333/tcp` : API loopback du Browser Broker ;
- `8443/tcp` : frontend KasmVNC interne avant publication Tailscale.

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

La GUI persistante livrée dans infra #804 se trouve dans [`gui/`](./gui/) : Xfce, GNOME keyring, Chrome Stable et KasmVNC sont supervisés par `browser-gui.service`. KasmVNC écoute uniquement sur `127.0.0.1:8443` et CDP sur `127.0.0.1:9222` jusqu'à leurs intégrations dédiées.

Le Browser Broker, la publication Tailscale canonique et le backup restent dans les issues infra #805 à #813.
