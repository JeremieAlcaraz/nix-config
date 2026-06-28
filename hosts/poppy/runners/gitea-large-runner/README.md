# Poppy high-capacity Gitea Actions runner

Declarative, infra-managed runner for opt-in heavy Gitea Actions jobs.

## Contract

- Host: `poppy`
- Runner name: `poppy-large-runner`
- Workflow label: `large-runner`
- Capacity: `1`
- Initial limits: `12g` RAM / `4` CPU
- Runtime: Podman behind systemd
- Gitea URL from Poppy: `http://host.tailnet.example:3000`
- Docker-compatible API: `/run/podman/podman.sock`, mounted into runner jobs as `/var/run/docker.sock`

## Files

- `config.yaml.template` is the non-secret act_runner configuration.
- `runner.env.template` documents the environment contract. The real `runner.env` is rendered on Poppy in a later secret-wiring task and must never be committed.
- `prepare-podman-api.sh` safely prepares the Podman Docker-compatible socket path.
- `podman-api-large-runner.service` exposes the rootful Podman API on `/run/podman/podman.sock`.
- `podman-gitea-large-runner.service` runs the bounded act_runner container.

## Scope boundaries

This task only versions and installs the runner configuration. It does not:

- render or commit a registration token;
- register a runner in Gitea;
- enable/start the runner service;
- migrate Dashboard or any other workflow to `large-runner`.

Those steps are covered by follow-up issues #414-#417.
