# Pi Telegram Channel on Anemone

Native systemd workload for the production `mimifit_assistant_bot`. One daemon owns Telegram polling and supervises one persistent `pi-isolated:mimifit` worker. Product skills/extensions come from the pinned MimiFit release; mutable sessions and Pi auth remain under `/var/lib/pi-telegram-channel`.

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

Stage never starts polling. Cutover assumes every legacy poller is stopped and fails closed on startup/health failure. Rollback always disables the new service first:

```bash
just anemone-pi-telegram-cutover rollback MIMIFIT-PI-TELEGRAM-CUTOVER
```

Never run rollback restoration of a legacy poller until the new service is fully stopped. No Tailscale/public listener is required; health binds to loopback only.
