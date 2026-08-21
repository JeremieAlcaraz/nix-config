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

Stage never starts polling and refuses to replace an active service. Cutover proves that no other local poller or daemon socket exists, then fails closed on startup/health failure. Rollback always disables the new service first:

```bash
just anemone-pi-telegram-cutover rollback MIMIFIT-PI-TELEGRAM-CUTOVER
```

Never run rollback restoration of a legacy poller until the new service is fully stopped. No Tailscale/public listener is required; health binds to loopback only.
