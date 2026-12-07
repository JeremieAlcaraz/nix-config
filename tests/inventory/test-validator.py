#!/usr/bin/env python3
"""End-to-end fixtures for the repository-local host inventory validator."""

from __future__ import annotations

import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
VALIDATOR = REPO_ROOT / "scripts/inventory/validate-host-inventory.py"
SCHEMA = REPO_ROOT / "schemas/host-inventory/v1.schema.json"
EXAMPLES = REPO_ROOT / "docs/reference/inventory/examples"


def write(path: Path, content: str = "fixture\n") -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")


def copy_example(root: Path, example: str, host: str, replacements: dict[str, str] | None = None) -> None:
    content = (EXAMPLES / example).read_text(encoding="utf-8")
    for old, new in (replacements or {}).items():
        content = content.replace(old, new)
    write(root / "hosts" / host / "inventory.yaml", content)


def prepare_valid_fleet(root: Path) -> None:
    copy_example(root, "proxmox-node.yaml", "daisy")
    copy_example(
        root,
        "template.yaml",
        "seedling",
        {"hypervisor: crocus": "hypervisor: daisy"},
    )
    copy_example(
        root,
        "proxmox-lxc.yaml",
        "anemone",
        {"source_node: crocus": "source_node: daisy"},
    )
    copy_example(
        root,
        "proxmox-qemu.yaml",
        "magnolia",
        {"hypervisor: muscari": "hypervisor: daisy"},
    )
    copy_example(root, "physical.yaml", "marigold")
    copy_example(root, "external-device.yaml", "orchid")

    host_paths = {
        "anemone": [
            "scripts/provision.sh",
            "scripts/apply.sh",
            "scripts/check.sh",
            "services/mimifit/.keep",
            "services/mimifit/backup/README.md",
            "runbook.md",
        ],
        "magnolia": ["configuration.nix", "scripts/check.sh", "README.md"],
        "daisy": ["scripts/check-host.sh", "runbook.md"],
        "marigold": ["configuration.nix", "scripts/check.sh", "README.md", "backups/marigold-essentials/.keep"],
        "seedling": [
            "scripts/check.sh",
            "runbook.md",
            "secrets/README.md",
        ],
        "orchid": ["scripts/setup-wizard.sh", "scripts/check.sh", "README.md"],
    }
    for host, relative_paths in host_paths.items():
        for relative_path in relative_paths:
            write(root / "hosts" / host / relative_path)

    write(
        root / "hosts/seedling/secrets/seedling.yaml.example",
        "runtime_env:\n  tailscale_auth_key: <RUNTIME>\n",
    )

    for relative_path in [
        "hosts/anemone/services/mimifit/secrets/mimifit.yaml",
        "hosts/magnolia/secrets/magnolia.yaml",
        "hosts/daisy/secrets/daisy.yaml",
        "hosts/marigold/secrets/marigold.yaml",
        "hosts/seedling/secrets/seedling.yaml",
    ]:
        write(root / relative_path, "sops:\n  mac: ENC[fixture]\n")

    for relative_path in [
        "scripts/rebuild-all.sh",
        "docs/reference/marigold-essentials-backup.md",
    ]:
        write(root / relative_path)

    targets = [
        "anemone-provision",
        "anemone-apply",
        "anemone-check",
        "rebuild-all",
        "magnolia-check",
        "daisy-check",
        "marigold-apply",
        "marigold-check",
        "seedling-check",
        "orchid-check",
    ]
    write(root / "justfile", "".join(f"{target}:\n    @true\n\n" for target in targets))


def run_validator(root: Path, strict: bool = False) -> subprocess.CompletedProcess[str]:
    command = [sys.executable, str(VALIDATOR), "--root", str(root), "--schema", str(SCHEMA)]
    if strict:
        command.append("--strict")
    return subprocess.run(command, text=True, capture_output=True, check=False)


def assert_result(result: subprocess.CompletedProcess[str], returncode: int, marker: str) -> None:
    output = result.stdout + result.stderr
    if result.returncode != returncode or marker not in output:
        raise AssertionError(
            f"expected rc={returncode} and marker={marker!r}\n"
            f"actual rc={result.returncode}\n{output}"
        )


def scenario(base: Path, name: str) -> Path:
    target = base.parent / name
    shutil.copytree(base, target)
    return target


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="inventory-validator-") as temp:
        temp_root = Path(temp)
        valid = temp_root / "valid"
        prepare_valid_fleet(valid)
        assert_result(run_validator(valid), 0, "SUMMARY v1=6 legacy=0 ok=6 warn=0 fail=0")

        folder_mismatch = scenario(valid, "folder-mismatch")
        (folder_mismatch / "hosts/anemone").rename(folder_mismatch / "hosts/wrong-name")
        assert_result(run_validator(folder_mismatch), 1, "FOLDER_NAME_MISMATCH")

        missing_parent = scenario(valid, "missing-parent")
        shutil.rmtree(missing_parent / "hosts/daisy")
        assert_result(run_validator(missing_parent), 1, "PARENT_NOT_FOUND")

        staged_relations = scenario(valid, "staged-relations")
        for host in ("daisy", "seedling", "marigold"):
            (staged_relations / f"hosts/{host}/inventory.yaml").unlink()
        assert_result(run_validator(staged_relations), 0, "WARN UNMIGRATED_RELATION")
        assert_result(run_validator(staged_relations, strict=True), 1, "FAIL UNMIGRATED_RELATION")

        missing_controller = scenario(valid, "missing-controller")
        path = missing_controller / "hosts/anemone/inventory.yaml"
        path.write_text(path.read_text().replace("controller: marigold", "controller: absent", 1))
        assert_result(run_validator(missing_controller), 1, "CONTROLLER_NOT_FOUND")

        wrong_parent_kind = scenario(valid, "wrong-parent-kind")
        path = wrong_parent_kind / "hosts/anemone/inventory.yaml"
        path.write_text(path.read_text().replace("hypervisor: daisy", "hypervisor: marigold", 1))
        assert_result(run_validator(wrong_parent_kind), 1, "PARENT_KIND_INVALID")

        duplicate_id = scenario(valid, "duplicate-id")
        path = duplicate_id / "hosts/magnolia/inventory.yaml"
        path.write_text(path.read_text().replace("vmid: 100", "vmid: 132", 1))
        assert_result(run_validator(duplicate_id), 1, "DUPLICATE_PROXMOX_ID")

        missing_template = scenario(valid, "missing-template")
        path = missing_template / "hosts/anemone/inventory.yaml"
        path.write_text(path.read_text().replace("host: seedling", "host: absent", 1))
        assert_result(run_validator(missing_template), 1, "TEMPLATE_NOT_FOUND")

        missing_source = scenario(valid, "missing-source")
        shutil.rmtree(missing_source / "hosts/anemone/services/mimifit")
        assert_result(run_validator(missing_source), 1, "PATH_NOT_FOUND")

        missing_target = scenario(valid, "missing-target")
        path = missing_target / "justfile"
        path.write_text(path.read_text().replace("anemone-check:\n    @true\n\n", ""))
        assert_result(run_validator(missing_target), 1, "JUST_TARGET_NOT_FOUND")

        duplicate_notion = scenario(valid, "duplicate-notion")
        path = duplicate_notion / "hosts/magnolia/inventory.yaml"
        insertion = "\n  notion:\n    database: Machines\n    page_id: 3a345368-aa31-8173-a17a-cdbaa97bee3b\n"
        path.write_text(path.read_text().replace("\n  management:\n", insertion + "\n  management:\n", 1))
        assert_result(run_validator(duplicate_notion), 1, "DUPLICATE_NOTION_PAGE")

        inline_secret = scenario(valid, "inline-secret")
        path = inline_secret / "hosts/anemone/inventory.yaml"
        path.write_text(path.read_text().replace("pocketbase: 8090", "pocketbase: 8090\n        token: 8091", 1))
        assert_result(run_validator(inline_secret), 1, "INLINE_SECRET_KEY")

        legacy_secret_path = scenario(valid, "legacy-secret-path")
        path = legacy_secret_path / "hosts/anemone/inventory.yaml"
        path.write_text(
            path.read_text().replace(
                "repo://hosts/anemone/services/mimifit/secrets/mimifit.yaml",
                "repo://secrets/anemone/anemone.yaml",
            )
        )
        write(legacy_secret_path / "secrets/anemone/anemone.yaml")
        assert_result(run_validator(legacy_secret_path), 1, "SECRET_MANIFEST_OWNERSHIP")

        cross_host_secret = scenario(valid, "cross-host-secret")
        path = cross_host_secret / "hosts/anemone/inventory.yaml"
        path.write_text(
            path.read_text().replace(
                "repo://hosts/anemone/services/mimifit/secrets/mimifit.yaml",
                "repo://hosts/magnolia/secrets/magnolia.yaml",
            )
        )
        assert_result(run_validator(cross_host_secret), 1, "SECRET_MANIFEST_OWNERSHIP")

        shared_secret = scenario(valid, "shared-secret")
        path = shared_secret / "hosts/anemone/inventory.yaml"
        path.write_text(
            path.read_text().replace(
                "repo://hosts/anemone/services/mimifit/secrets/mimifit.yaml",
                "repo://secrets/common.yaml",
            )
        )
        write(shared_secret / "secrets/common.yaml", "sops:\n  mac: ENC[fixture]\n")
        assert_result(run_validator(shared_secret), 0, "SUMMARY v1=6 legacy=0 ok=6 warn=0 fail=0")

        plaintext_secret = scenario(valid, "plaintext-secret")
        write(
            plaintext_secret / "hosts/anemone/services/mimifit/secrets/mimifit.yaml",
            "api_token: plaintext\n",
        )
        assert_result(run_validator(plaintext_secret), 1, "SECRET_MANIFEST_PLAINTEXT")

        runtime_env = scenario(valid, "runtime-env")
        path = runtime_env / "hosts/anemone/inventory.yaml"
        path.write_text(
            path.read_text().replace(
                "provider: sops\n    manifest: repo://hosts/anemone/services/mimifit/secrets/mimifit.yaml",
                "provider: runtime-env\n    manifest: services/mimifit/secrets/mimifit.yaml.example\n    documentation: services/mimifit/secrets/README.md",
            )
        )
        write(runtime_env / "hosts/anemone/services/mimifit/secrets/mimifit.yaml.example", "mimifit:\n  token: <RUNTIME>\n")
        write(runtime_env / "hosts/anemone/services/mimifit/secrets/README.md", "# Runtime secrets\n")
        assert_result(run_validator(runtime_env), 0, "SUMMARY v1=6 legacy=0 ok=6 warn=0 fail=0")

        host_runtime_env = scenario(runtime_env, "host-runtime-env")
        path = host_runtime_env / "hosts/anemone/inventory.yaml"
        path.write_text(
            path.read_text()
            .replace("services/mimifit/secrets/mimifit.yaml.example", "secrets/anemone.yaml.example")
            .replace("services/mimifit/secrets/README.md", "secrets/README.md")
        )
        write(host_runtime_env / "hosts/anemone/secrets/anemone.yaml.example", "runtime_env:\n  token: <RUNTIME>\n")
        write(host_runtime_env / "hosts/anemone/secrets/README.md", "# Host runtime secrets\n")
        assert_result(run_validator(host_runtime_env), 0, "SUMMARY v1=6 legacy=0 ok=6 warn=0 fail=0")

        runtime_readme = scenario(runtime_env, "runtime-readme")
        path = runtime_readme / "hosts/anemone/inventory.yaml"
        path.write_text(path.read_text().replace("mimifit.yaml.example", "README.md", 1))
        assert_result(run_validator(runtime_readme), 1, "SCHEMA_INVALID")

        undeclared_workload_secret = scenario(valid, "undeclared-workload-secret")
        path = undeclared_workload_secret / "hosts/anemone/inventory.yaml"
        path.write_text(
            path.read_text().replace(
                "services/mimifit/secrets/mimifit.yaml",
                "services/unknown/secrets/unknown.yaml",
            )
        )
        write(
            undeclared_workload_secret / "hosts/anemone/services/unknown/secrets/unknown.yaml",
            "sops:\n  mac: ENC[fixture]\n",
        )
        assert_result(run_validator(undeclared_workload_secret), 1, "SECRET_MANIFEST_OWNERSHIP")

        undeclared_documentation = scenario(runtime_env, "undeclared-documentation")
        path = undeclared_documentation / "hosts/anemone/inventory.yaml"
        path.write_text(
            path.read_text().replace(
                "services/mimifit/secrets/README.md",
                "services/unknown/secrets/README.md",
            )
        )
        write(undeclared_documentation / "hosts/anemone/services/unknown/secrets/README.md", "# Wrong owner\n")
        assert_result(run_validator(undeclared_documentation), 1, "SECRET_DOCUMENTATION_OWNERSHIP")

        sops_example = scenario(valid, "sops-example")
        path = sops_example / "hosts/anemone/inventory.yaml"
        path.write_text(path.read_text().replace("mimifit.yaml", "mimifit.yaml.example", 1))
        write(sops_example / "hosts/anemone/services/mimifit/secrets/mimifit.yaml.example", "mimifit:\n  token: <SOPS>\n")
        assert_result(run_validator(sops_example), 1, "SCHEMA_INVALID")

        runtime_not_mapping = scenario(runtime_env, "runtime-not-mapping")
        write(runtime_not_mapping / "hosts/anemone/services/mimifit/secrets/mimifit.yaml.example", "- invalid\n")
        assert_result(run_validator(runtime_not_mapping), 1, "SECRET_MANIFEST_NOT_MACHINE_READABLE")

        # Several secret providers (infra#935): marigold declares sops + one-password.
        providers = scenario(valid, "secret-providers")
        path = providers / "hosts/marigold/inventory.yaml"
        path.write_text(
            path.read_text().replace(
                "    provider: sops\n    manifest: repo://hosts/marigold/secrets/marigold.yaml\n",
                "    providers:\n"
                "      - provider: sops\n"
                "        manifest: repo://hosts/marigold/secrets/marigold.yaml\n"
                "      - provider: one-password\n"
                "        manifest: backups/marigold-essentials/.env.tpl\n",
            )
        )
        template = providers / "hosts/marigold/backups/marigold-essentials/.env.tpl"
        write(template, "RESTIC_PASSWORD={{ op://agents/infra-marigold-restic-env/RESTIC_PASSWORD }}\nBACKUP_TAG=fixture\n")
        assert_result(run_validator(providers), 0, "SUMMARY v1=6 legacy=0 ok=6 warn=0 fail=0")

        personal_reference = scenario(providers, "secret-providers-personal")
        write(
            personal_reference / "hosts/marigold/backups/marigold-essentials/.env.tpl",
            "RESTIC_PASSWORD={{ op://Personal/infra-marigold-restic-env/RESTIC_PASSWORD }}\n",
        )
        assert_result(run_validator(personal_reference), 1, "SECRET_TEMPLATE_REFERENCE")

        no_reference = scenario(providers, "secret-providers-no-reference")
        write(
            no_reference / "hosts/marigold/backups/marigold-essentials/.env.tpl",
            "# was op://agents/infra-marigold-restic-env/RESTIC_PASSWORD\nRESTIC_PASSWORD=plaintext\n",
        )
        assert_result(run_validator(no_reference), 1, "SECRET_TEMPLATE_REFERENCE")

        duplicate = scenario(providers, "secret-providers-duplicate")
        path = duplicate / "hosts/marigold/inventory.yaml"
        path.write_text(
            path.read_text().replace(
                "        manifest: backups/marigold-essentials/.env.tpl\n",
                "        manifest: backups/marigold-essentials/.env.tpl\n"
                "      - provider: one-password\n"
                "        manifest: backups/marigold-essentials/.env.tpl\n",
            )
        )
        assert_result(run_validator(duplicate), 1, "SECRET_PROVIDER_DUPLICATE")

        foreign_template = scenario(providers, "secret-providers-foreign-template")
        path = foreign_template / "hosts/marigold/inventory.yaml"
        path.write_text(
            path.read_text().replace(
                "manifest: backups/marigold-essentials/.env.tpl",
                "manifest: repo://hosts/anemone/.env.tpl",
            )
        )
        write(foreign_template / "hosts/anemone/.env.tpl", "TOKEN={{ op://agents/anemone-env/TOKEN }}\n")
        assert_result(run_validator(foreign_template), 1, "SECRET_MANIFEST_OWNERSHIP")

        missing_template = scenario(providers, "secret-providers-missing-template")
        (missing_template / "hosts/marigold/backups/marigold-essentials/.env.tpl").unlink()
        assert_result(run_validator(missing_template), 1, "PATH_NOT_FOUND")

        management_placeholder = scenario(valid, "management-placeholder")
        write(
            management_placeholder / "hosts/anemone/scripts/provision.sh",
            "#!/usr/bin/env bash\n# INFRA_PLACEHOLDER: provisioning\nexit 1\n",
        )
        assert_result(run_validator(management_placeholder), 1, "MANAGEMENT_PLACEHOLDER")

        schema_invalid = scenario(valid, "schema-invalid")
        path = schema_invalid / "hosts/anemone/inventory.yaml"
        path.write_text(path.read_text().replace("lifecycle: active", "lifecycle: unknown", 1))
        assert_result(run_validator(schema_invalid), 1, "SCHEMA_INVALID")

        legacy = temp_root / "legacy"
        write(legacy / "hosts/legacy/inventory.yaml", "host: legacy\nstatus: running\n")
        write(legacy / "justfile", "noop:\n    @true\n")
        assert_result(run_validator(legacy), 0, "WARN LEGACY_INVENTORY")
        assert_result(run_validator(legacy, strict=True), 1, "FAIL LEGACY_INVENTORY")

        nested = temp_root / "nested"
        write(nested / "hosts/parent/apps/child/inventory.yaml", "host: child\n")
        write(nested / "justfile", "noop:\n    @true\n")
        assert_result(run_validator(nested), 0, "WARN NESTED_INVENTORY")
        assert_result(run_validator(nested, strict=True), 1, "FAIL NESTED_INVENTORY")

    print("inventory validator tests: valid fleet, 26 invalid/compatibility and 6 secret-provider scenarios passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
