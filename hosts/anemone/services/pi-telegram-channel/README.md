# Pi Telegram Channel on Anemone

Native systemd workload for the production `mimifit_assistant_bot`. One daemon owns Telegram polling and supervises one persistent `pi-isolated:mimifit` worker. Product skills/extensions come from the pinned MimiFit release through `.pi/extensions/mimifit` and `@mimifit/assistant-core`; mutable sessions and Pi auth remain under `/var/lib/pi-telegram-channel`. Its soft `Wants` dependency keeps the poller alive across the planned PocketBase backup stop/start cycle.

## Safe sequence

```bash
just anemone-pi-telegram-stage
just anemone-pi-telegram-secrets
just anemone-pi-telegram-cutover

# after reviewed commit and explicit production approval
just anemone-pi-telegram-stage stage
just anemone-pi-telegram-secrets prepare MIMIFIT-PI-TELEGRAM-PROD
just anemone-pi-telegram-secrets apply MIMIFIT-PI-TELEGRAM-PROD
just anemone-pi-telegram-cutover apply MIMIFIT-PI-TELEGRAM-CUTOVER
just anemone-pi-telegram-check
```

Stage never starts polling and refuses to replace an active service. Before switching the immutable package/product symlinks or configuration, it preserves the previous releases, profile and unit under root-only `/var/lib/pi-telegram-channel/rollback-pre-unified`. Cutover proves that no other local poller or daemon socket exists, then fails closed on startup/health failure. Rollback always disables the new service first, restores those previous artifacts, and deliberately leaves the previous poller stopped:

```bash
just anemone-pi-telegram-cutover rollback MIMIFIT-PI-TELEGRAM-CUTOVER
```

Never start the restored previous poller until the new service is fully stopped and its socket is absent. No Tailscale/public listener is required; health binds to loopback only.
