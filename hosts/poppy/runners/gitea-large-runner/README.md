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
- `prepare-podman-api.sh` safely prepares the Podman Docker-compatible socket path and fails if `/run/podman/podman.sock` is not active when required. It is non-mutating for BuildKit by default; `--fix-buildkit` must be passed explicitly from service/deploy preflight paths.
- `check-buildkit-resource-limits.sh` verifies that existing `buildx_buildkit*` containers are bounded to the expected `12g / 4 CPU` limits; with `--fix`, it applies those limits with `podman/docker update` before checking.
- `podman-api-large-runner.service` is a oneshot preflight for the existing Podman socket; it does not start a competing `podman system service` and explicitly remediates existing BuildKit containers via `prepare-podman-api.sh --fix-buildkit`.
- `podman-gitea-large-runner.service` runs the bounded act_runner container and also fixes/checks existing BuildKit containers before start.

## Scope boundaries

This task only versions and installs the runner configuration. It does not:

- render or commit a registration token;
- register a runner in Gitea;
- enable/start the runner service;
- migrate Dashboard or any other workflow to `large-runner`.

Those steps are covered by follow-up issues #414-#417.

## BuildKit guardrail

The runner and act_runner job containers are configured with `12g / 4 CPU` limits. Buildx may create separate `buildx_buildkit*` containers through the host Podman socket, so smoke workflows should create builders with equivalent driver limits and then run `check-buildkit-resource-limits.sh`.

If a workflow leaves behind an unbounded BuildKit container, the declarative preflight remediates it with:

```bash
/root/runners/gitea-large-runner/check-buildkit-resource-limits.sh --fix
```

This applies `12g / 4 CPU` to every `buildx_buildkit*` container on Poppy, then verifies the resulting limits. That broad scope is intentional for this host because Buildx builders are created through the shared host Podman socket and may outlive individual runner jobs. The plain check mode remains available so CI and `scripts/poppy/check.sh` can fail clearly if limits drift without mutating containers.
