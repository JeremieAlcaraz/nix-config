# Daisy native high-capacity Gitea Actions runner

Dedicated native `act_runner` for opt-in heavy Gitea Actions jobs.

## Contract

- Proxmox node: `daisy`
- CTID: `130`
- CT hostname: `tulip`
- Runner name: `daisy-large-runner`
- Workflow label: `large-runner`
- Executor label: `large-runner:host`
- Capacity: `1`
- CT cap: `12 GiB` RAM / low swap, so a runaway build mostly hurts `tulip`, not `daisy`
- Runtime: native `act_runner` binary in the dedicated CT
- Gitea URL from Tulip: `http://host.tailnet.example:3000`
- Podman: removed after native runner validation
- Smoke validation: infra Actions run `4489`, job `smoke`, runner `daisy-large-runner`

## Why host mode

The Poppy runner used a containerized `act_runner` with a Podman socket. That pattern is not safe on Daisy LXC: a test start in unprivileged CT `tulip` reproduced the `crun` D-state / RCU-stall symptom previously seen with unsafe nested container patterns.

Gitea's official act_runner docs state that host mode runs jobs directly on the host and does not require Docker when jobs are intended to run on the host. For this CT, `host` means the isolated `tulip` CT boundary.

## Guardrails

- CT is dedicated to the runner.
- CT memory cap is the main blast-radius boundary.
- `capacity: 1` prevents concurrent heavy jobs.
- `check-memory-available.sh` fails runner start when the CT has less than `6 GiB` available.
- Workflows that build images should use Buildah with explicit `vfs` storage and `chroot` isolation rather than `docker buildx`/persistent BuildKit containers.

## Runtime paths

- Runner root: `/root/runners/gitea-large-runner`
- Mutable runner state: `/root/runners/gitea-large-runner/data`
- Secret env file: `/root/runners/gitea-large-runner/runner.env` (`0400`, never committed)
- Config: `/root/runners/gitea-large-runner/config.yaml`
- Binary: `/usr/local/bin/act_runner`

## Install / apply

Canonical dry-run and explicit apply:

```bash
just host-apply tulip
HOST_RUNTIME_ENV_FILE=/secure/runner.env just host-apply tulip apply
```

The apply preserves `data/.runner` when present, installs the pinned binary and restarts the native service. Lower-level manual equivalent:

```bash
scp -r hosts/tulip/services/gitea-large-runner root@tulip:/root/runners/
ssh root@tulip 'cd /root/runners/gitea-large-runner && ./install-act-runner.sh'
ssh root@tulip 'install -m 0644 /root/runners/gitea-large-runner/config.yaml.template /root/runners/gitea-large-runner/config.yaml'
ssh root@tulip 'install -m 0644 /root/runners/gitea-large-runner/gitea-large-runner.service /etc/systemd/system/gitea-large-runner.service'
# render /root/runners/gitea-large-runner/runner.env from secrets, mode 0400
ssh root@tulip 'systemctl daemon-reload && systemctl enable --now gitea-large-runner.service'
```

After validation, Podman can stay absent from `tulip`. Do not reinstall Podman/Docker for this runner.

## Operations

```bash
ssh root@tulip 'systemctl status gitea-large-runner.service --no-pager -l'
ssh root@tulip 'journalctl -u gitea-large-runner.service -n 120 --no-pager'
ssh root@tulip '/root/runners/gitea-large-runner/check-memory-available.sh'
ssh root@tulip 'pgrep -af act_runner'
ssh root@tulip 'command -v podman || echo podman_absent'
```

Disable quickly:

```bash
ssh root@tulip 'systemctl disable --now gitea-large-runner.service'
```

Remove registration state before re-registering:

```bash
ssh root@tulip 'systemctl stop gitea-large-runner.service; rm -f /root/runners/gitea-large-runner/data/.runner'
```
