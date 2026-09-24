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

L'implémentation commence dans les issues infra #804 à #813. Ce dossier ne contient encore aucun runtime exécutable.
