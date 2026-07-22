# AI worker

Long-lived sandbox worker for AI agents, browser automation and remote Pi tasks. Workspaces under `/srv/pi-worker/runs` are ephemeral; selected artifacts must be returned to Marigold before cleanup.

The service contract includes the runtime sync exclusions, task project exclusions, environment shape and secrets policy stored in this directory. Host bootstrap and orchestration remain under `../../scripts/` because they manage the whole Aster machine.
