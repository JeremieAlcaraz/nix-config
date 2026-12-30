#!/usr/bin/env python3
from __future__ import annotations

import json
import os
import shutil
import stat
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CHECKER = ROOT / "scripts/inventory/check-host-skeleton.py"
RUNTIME = ROOT / "scripts/inventory/check-host-runtime.sh"


def inventory(kind: str = "proxmox-lxc", mode: str = "scripts", source: str = "services/app") -> dict:
    placement = {"cluster": "test", "platform": "proxmox", "hypervisor": "node", "ctid": 101}
    return {
        "api_version": "infra.jeremiealcaraz.com/v1",
        "kind": kind,
        "metadata": {"name": "fixture", "lifecycle": "active"},
        "spec": {
            "placement": placement,
            "os": {"configuration": {"mode": mode}},
            "workloads": [{"name": "app", "source": source}],
            "management": {
                "check": {
                    "entrypoint": "scripts/check.sh",
                    "command": "just host-check fixture",
                }
            },
        },
    }


def write_host(root: Path, data: dict) -> Path:
    host = root / "hosts/fixture"
    (host / "scripts").mkdir(parents=True)
    (host / "services/app").mkdir(parents=True)
    (host / "inventory.yaml").write_text(json.dumps(data))
    (host / "README.md").write_text("# Fixture\n")
    (host / "runbook.md").write_text("# Runbook\n")
    check = host / "scripts/check.sh"
    check.write_text("#!/usr/bin/env bash\nexit 0\n")
    check.chmod(check.stat().st_mode | stat.S_IXUSR)
    return host


def run(root: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [str(CHECKER), "--root", str(root)], capture_output=True, text=True
    )


def main() -> None:
    kind_modes = {
        "physical": "nix-darwin-flake",
        "proxmox-node": "external",
        "proxmox-qemu": "nixos-flake",
        "proxmox-lxc": "scripts",
        "template": "image",
        "external-device": "scripts",
    }
    for kind, mode in kind_modes.items():
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            data = inventory(kind=kind, mode=mode)
            if kind == "template":
                data["spec"]["workloads"] = []
            host = write_host(root, data)
            if kind == "template":
                shutil.rmtree(host / "services")
            if mode in {"nixos-flake", "nix-darwin-flake"}:
                (host / "configuration.nix").write_text("{}\n")
            if mode == "nixos-flake":
                (host / "hardware-configuration.nix").write_text("{}\n")
            result = run(root)
            assert result.returncode == 0, f"{kind}: {result.stderr}"

    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        host = write_host(root, inventory())
        result = run(root)
        assert result.returncode == 0, result.stderr

        (host / "runbook.md").unlink()
        result = run(root)
        assert "MISSING_RUNBOOK" in result.stderr
        (host / "runbook.md").write_text("# Runbook\n")

        data = inventory(source=".")
        (host / "inventory.yaml").write_text(json.dumps(data))
        result = run(root)
        assert "WORKLOAD_SOURCE" in result.stderr

        data = inventory(mode="external")
        (host / "inventory.yaml").write_text(json.dumps(data))
        (host / "configuration.nix").write_text("{}\n")
        result = run(root)
        assert "FORBIDDEN_NIX_CONFIG" in result.stderr
        (host / "configuration.nix").unlink()
        (host / "hardware-configuration.nix").write_text("{}\n")
        result = run(root)
        assert "FORBIDDEN_HARDWARE_CONFIG" in result.stderr
        (host / "hardware-configuration.nix").unlink()

        (host / "scripts/check.sh").write_text(
            "#!/usr/bin/env bash\nmkdir -p /tmp/not-read-only\n"
        )
        result = run(root)
        assert "MUTATING_CHECK" in result.stderr

        installer = '"$(dirname "$0")/install-app.sh"'
        for command, allowed in {
            f"{installer} --verify": True,
            f"{installer} --verify || exit 1": True,
            installer: False,
            f"{installer} --install": False,
            f"{installer} --verify --force": False,
            f"{installer} --verify && mkdir -p /tmp/not-read-only": False,
            "install -m 0644 a b": False,
        }.items():
            (host / "scripts/check.sh").write_text(f"#!/usr/bin/env bash\n{command}\n")
            result = run(root)
            assert ("MUTATING_CHECK" not in result.stderr) is allowed, command
        (host / "scripts/check.sh").write_text("#!/usr/bin/env bash\nexit 0\n")

        data = inventory()
        data["spec"]["management"]["check"] = {
            "entrypoint": "repo://scripts/inventory/validate-host-inventory.py",
            "command": "just inventory-validate",
        }
        (host / "inventory.yaml").write_text(json.dumps(data))
        result = run(root)
        assert "STATIC_ONLY_CHECK" in result.stderr

    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        data = inventory()
        host = write_host(root, data)
        fake_bin = root / "bin"
        fake_bin.mkdir()
        ssh = fake_bin / "ssh"
        ssh.write_text(
            "#!/usr/bin/env bash\n"
            "printf '%s\\n' '{\"vmid\":101,\"status\":\"running\"}'\n"
        )
        ssh.chmod(0o755)
        env = os.environ.copy()
        env["INFRA_ROOT"] = str(root)
        env["PATH"] = f"{fake_bin}:{env['PATH']}"
        result = subprocess.run(
            [str(RUNTIME), "--host", "fixture"], env=env, capture_output=True, text=True
        )
        assert result.returncode == 0, result.stderr
        assert "OK runtime" in result.stdout

    print("host skeleton tests passed")


if __name__ == "__main__":
    main()
