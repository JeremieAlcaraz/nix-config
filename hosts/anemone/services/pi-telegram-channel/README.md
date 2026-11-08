# Pi Telegram Channel on Anemone

Native systemd workload for the production `mimifit_assistant_bot`. One daemon owns Telegram polling and supervises one persistent `pi-isolated:mimifit` worker. Product skills/extensions come from the pinned MimiFit release through `.pi/extensions/mimifit` and `@mimifit/assistant-core`; mutable sessions and Pi auth remain under `/var/lib/pi-telegram-channel`. Its soft `Wants` dependency keeps the poller alive across the planned PocketBase backup stop/start cycle.

Anemone uses ifupdown/dhclient, so Debian `resolvconf` owns `/etc/resolv.conf` and composes LAN/public DNS with Tailscale MagicDNS. `/etc/.pve-ignore.resolv.conf` prevents Proxmox from replacing that managed symlink when the CT starts. The Telegram preflight and production check derive the Clover hostname from the private agent model configuration, require normal host resolution and probe TLS connectivity without sending the model credential.

The service deliberately backs off from 30 seconds to 5 minutes and stops after five starts in 30 minutes. This bounds credential-mount churn during a persistent Telegram/network failure; the Daisy textfile collector and Myosotis alerts report repeated restarts or an inactive service. Runtime `8acfbbe30f8a1c9fc7310b107939b255250014df` and later (Pi 1.4.0 since `262c355a`) tolerate transient network/HTTP failures, records `polling.consecutiveFailures` in health, and only lets the watchdog declare an idle poll stale after the configured consecutive-failure threshold. Keep `LoadCredential=`: moving the bot token into an environment file would weaken secret isolation without fixing the kernel defect that caused incident #818.

## Safe sequence

```bash
just anemone-tailscale-dns
just anemone-pi-telegram-stage
just anemone-pi-telegram-secrets
just anemone-pi-telegram-prepare
just anemone-pi-telegram-cutover

# initial install, after reviewed commit and explicit production approval
just anemone-pi-telegram-stage stage
just anemone-pi-telegram-secrets prepare MIMIFIT-PI-TELEGRAM-PROD
just anemone-pi-telegram-secrets apply MIMIFIT-PI-TELEGRAM-PROD
just anemone-pi-telegram-cutover apply MIMIFIT-PI-TELEGRAM-CUTOVER
just anemone-pi-telegram-check

# one-time/durable DNS convergence before model-backed cutover
just anemone-tailscale-dns apply ANEMONE-TAILSCALE-DNS-CONVERGE

# steady-state update of the sole production poller
# prepare refuses to stop unless the ignored daemon.env matches the declared SHA-256
just anemone-pi-telegram-prepare stop MIMIFIT-PI-TELEGRAM-CUTOVER
just anemone-pi-telegram-stage stage
just anemone-pi-telegram-cutover apply MIMIFIT-PI-TELEGRAM-CUTOVER
just anemone-pi-telegram-check
```

The prepare step verifies PocketBase, Pi Web and Caddy PID boundaries before stopping the sole poller and waits for both its process and socket to disappear. Stage never starts polling and refuses to replace an active service. Before switching the immutable package/product symlinks or configuration, it preserves the previous releases, profile and unit under root-only `/var/lib/pi-telegram-channel/rollback-pre-unified`. Cutover proves that no other local poller or daemon socket exists, then fails closed on startup/health failure. Rollback always disables the new service first, restores those previous artifacts, and deliberately leaves the previous poller stopped:

```bash
just anemone-pi-telegram-cutover rollback MIMIFIT-PI-TELEGRAM-CUTOVER
```

Never start the restored previous poller until the new service is fully stopped and its socket is absent. If staging aborts, run the guarded rollback and then `just anemone-pi-telegram-prepare resume MIMIFIT-PI-TELEGRAM-CUTOVER`; resume validates health, exactly one poller and unchanged PocketBase/Pi Web/Caddy PIDs. No Tailscale/public listener is required; health binds to loopback only.
