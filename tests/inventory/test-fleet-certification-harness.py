#!/usr/bin/env python3
from __future__ import annotations

import importlib.util
from collections import Counter
from copy import deepcopy
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PLANNER = ROOT / "scripts/inventory/plan-fleet-certification.py"
CLEANUP = ROOT / "scripts/inventory/verify-test-cleanup.py"
RUNNER = ROOT / "scripts/inventory/run-host-certification.sh"
POLICY = json.loads((ROOT / "scripts/inventory/fleet-certification-policy.json").read_text())

spec = importlib.util.spec_from_file_location("fleet_certification", PLANNER)
assert spec and spec.loader
module = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = module
spec.loader.exec_module(module)


def run(command: list[str], env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(command, capture_output=True, text=True, env=env)


def assert_inventory_coverage(matrix: dict, root: Path) -> None:
    """Oracle indépendant : présence, classification et compteurs, sans taille de flotte figée."""
    inventories = {path.parent.name: module.load_yaml(path) for path in (root / 'hosts').glob('*/inventory.yaml')}
    rows = matrix['rows']
    assert len(rows) == len(inventories) == matrix['host_count']
    assert len({row['host'] for row in rows}) == len(rows), 'Duplicate host'
    assert {row['host'] for row in rows} == set(inventories), 'Missing or foreign host'
    modes, results = Counter(), Counter()
    for row in rows:
        data = inventories[row['host']]
        metadata, spec = data['metadata'], data['spec']
        assert metadata['name'] == row['host']
        mode = 'negative-contract' if metadata['lifecycle'] in {'retired', 'missing'} else POLICY['kind_modes'][data['kind']]
        assert row['mode'] == mode, 'Incorrect host classification'
        assert row['kind'] == data['kind'] and row['lifecycle'] == metadata['lifecycle']
        backup = spec.get('backup', {})
        result = 'N/A' if mode == 'negative-contract' else 'BLOCKED' if backup.get('required') and not backup.get('configured') else 'PENDING'
        result = POLICY.get('result_overrides', {}).get(row['host'], {}).get('result', result)
        assert row['result'] == result, 'Incorrect certification result'
        modes[mode] += 1
        results[result] += 1
    assert matrix['mode_counts'] == dict(modes), 'Incorrect mode counters'
    assert matrix['result_counts'] == dict(results), 'Incorrect result counters'


def main() -> None:
    matrix = module.build_matrix(ROOT, POLICY)
    assert_inventory_coverage(matrix, ROOT)
    # Prouver que l'oracle rejette omissions, doublons, classifications et agrégats faux.
    for fault in ['missing', 'duplicate', 'classification', 'count']:
        broken = deepcopy(matrix)
        if fault == 'missing':
            broken['rows'].pop()
        elif fault == 'duplicate':
            broken['rows'][-1] = deepcopy(broken['rows'][0])
        elif fault == 'classification':
            broken['rows'][0]['mode'] = 'invalid'
        else:
            broken['result_counts']['PENDING'] = broken['result_counts'].get('PENDING', 0) + 1
        try:
            assert_inventory_coverage(broken, ROOT)
        except AssertionError:
            pass
        else:
            raise AssertionError(f'Coverage oracle accepted {fault}')
    # Une vraie entrée supplémentaire doit être admise et conservée, pas filtrée.
    with tempfile.TemporaryDirectory() as growth:
        fixture = Path(growth)
        (fixture / 'hosts').mkdir()
        for path in (ROOT / 'hosts').glob('*/inventory.yaml'):
            (fixture / 'hosts' / path.parent.name).symlink_to(path.parent, target_is_directory=True)
        lab = fixture / 'hosts' / 'cardinality-lab'
        assert not lab.exists()
        lab.mkdir()
        (lab / 'inventory.yaml').write_text(json.dumps({
            'api_version': 'infra.jeremiealcaraz.com/v1', 'kind': 'proxmox-lxc',
            'metadata': {'name': 'cardinality-lab', 'lifecycle': 'active', 'environment': 'lab'},
            'spec': {'placement': {'hypervisor': 'daisy', 'ctid': 999999}, 'workloads': [],
                     'backup': {'required': False, 'configured': False}},
        }))
        grown = module.build_matrix(fixture, POLICY)
        assert_inventory_coverage(grown, fixture)
        assert grown['host_count'] == matrix['host_count'] + 1
        assert grown['mode_counts']['lxc-reconstruction'] == matrix['mode_counts'].get('lxc-reconstruction', 0) + 1
        assert grown['result_counts']['PENDING'] == matrix['result_counts'].get('PENDING', 0) + 1
    by_host = {row["host"]: row for row in matrix["rows"]}
    assert by_host["wisteria"]["result"] == "N/A"
    assert by_host["wisteria"]["lifecycle"] == "retired"
    assert by_host["foxglove"]["result"] == "N/A"
    assert by_host["foxglove"]["lifecycle"] == "retired"
    assert by_host["foxglove"]["evidence"] == ["hosts/foxglove/RETIREMENT.md"]
    assert by_host["edelweiss"]["result"] == "PASS-NO-RESTORE"
    assert by_host["edelweiss"]["evidence"] == ["docs/inventory/EDELWEISS-CERTIFICATION-2026-07-24.md"]
    assert by_host["verbena"]["result"] == "PASS-NO-RESTORE"
    assert by_host["verbena"]["evidence"] == ["docs/inventory/VERBENA-CERTIFICATION-2026-07-24.md"]
    assert by_host["seedling"]["result"] == "PASS-NO-RESTORE"
    assert by_host["seedling"]["evidence"] == ["docs/inventory/SEEDLING-CERTIFICATION-2026-07-25.md"]
    assert by_host["anemone"]["result"] == "PASS-NO-RESTORE"
    assert by_host["anemone"]["evidence"] == ["docs/inventory/ANEMONE-CERTIFICATION-2026-07-25.md"]
    assert by_host["aster"]["result"] == "PASS-NO-RESTORE"
    assert by_host["aster"]["evidence"] == ["docs/inventory/ASTER-CERTIFICATION-2026-07-25.md"]
    assert by_host["azalea"]["result"] == "PASS"
    assert by_host["azalea"]["lifecycle"] == "retired"
    assert by_host["azalea"]["evidence"] == ["docs/inventory/AZALEA-CERTIFICATION-2026-07-26.md"]
    assert by_host["bellflower"]["result"] == "PASS"
    assert by_host["bellflower"]["evidence"] == ["docs/inventory/BELLFLOWER-CERTIFICATION-2026-07-26.md"]
    assert by_host["calendula"]["result"] == "PASS"
    assert by_host["camellia"]["result"] == "PASS-NO-RESTORE"
    assert by_host["camellia"]["evidence"] == ["docs/inventory/CAMELLIA-CERTIFICATION-2026-07-26.md"]
    assert by_host["carnation"]["result"] == "PASS"
    assert by_host["carnation"]["evidence"] == ["docs/inventory/CARNATION-CERTIFICATION-2026-07-27.md"]
    assert by_host["clover"]["result"] == "PASS"
    assert by_host["clover"]["evidence"] == ["docs/inventory/CLOVER-CERTIFICATION-2026-07-27.md"]
    assert by_host["calendula"]["evidence"] == ["docs/inventory/CALENDULA-CERTIFICATION-2026-07-26.md"]
    assert by_host["marigold"]["mode"] == "read-only"
    assert by_host["lavender"]["mode"] == "lxc-reconstruction"
    assert by_host["lavender"]["result"] == "PENDING"
    assert by_host["bluebell"]["mode"] == "lxc-reconstruction"
    assert by_host["bluebell"]["result"] == "PENDING"
    assert by_host["buttercup"]["result"] == "PENDING"
    assert by_host["buttercup"]["backup"] == {"required": True, "configured": True, "strategy": "restic"}
    assert by_host["jasmine"]["backup"] == {"required": True, "configured": True, "strategy": "restic"}

    with tempfile.TemporaryDirectory() as temp:
        temp_path = Path(temp)
        env = os.environ.copy()
        env["XDG_STATE_HOME"] = str(temp_path / "state")
        original = os.environ.get("XDG_STATE_HOME")
        os.environ["XDG_STATE_HOME"] = env["XDG_STATE_HOME"]
        try:
            plan = module.host_plan(matrix, "edelweiss", POLICY, "deadbeef")
            assert plan["confirmation"].startswith("certify:edelweiss:")
            assert plan["adapter"]["temporary_object_id"] == 9101
            assert plan["adapter"]["network_policy"] == "link-down"
            assert not plan["blocked_by_open_ledger"]
            verbena_plan = module.host_plan(matrix, "verbena", POLICY, "deadbeef")
            assert verbena_plan["confirmation"].startswith("certify:verbena:")
            assert verbena_plan["adapter"]["source_node"] == "crocus"
            assert verbena_plan["adapter"]["source_vmid"] == 104
            assert verbena_plan["adapter"]["temporary_object_id"] == 9104
            assert verbena_plan["adapter"]["temporary_name"] == "verbena-cert"
            assert verbena_plan["adapter"]["network_policy"] == "link-down"
            seedling_plan = module.host_plan(matrix, "seedling", POLICY, "deadbeef")
            assert seedling_plan["confirmation"].startswith("certify:seedling:")
            assert seedling_plan["adapter"]["source_node"] == "crocus"
            assert seedling_plan["adapter"]["source_vmid"] == 106
            assert seedling_plan["adapter"]["temporary_object_id"] == 9106
            assert seedling_plan["adapter"]["temporary_name"] == "seedling-cert"
            assert seedling_plan["adapter"]["network_policy"] == "link-down"
            anemone_plan = module.host_plan(matrix, "anemone", POLICY, "deadbeef")
            assert anemone_plan["confirmation"].startswith("certify:anemone:")
            assert anemone_plan["adapter"]["source_node"] == "crocus"
            assert anemone_plan["adapter"]["target_node"] == "daisy"
            assert anemone_plan["adapter"]["temporary_object_id"] == 9132
            assert anemone_plan["adapter"]["temporary_name"] == "anemone-cert"
            assert anemone_plan["adapter"]["production_ctid"] == 132
            assert anemone_plan["adapter"]["network_policy"] == "real-join"
            aster_plan = module.host_plan(matrix, "aster", POLICY, "deadbeef")
            assert aster_plan["confirmation"].startswith("certify:aster:")
            assert aster_plan["adapter"]["source_node"] == "crocus"
            assert aster_plan["adapter"]["temporary_object_id"] == 9112
            assert aster_plan["adapter"]["temporary_name"] == "aster-cert"
            assert aster_plan["adapter"]["production_ctid"] == 112
            assert aster_plan["adapter"]["network_policy"] == "real-join"
            assert len(aster_plan["adapter"]["pi_source_commit"]) == 40
            assert len(aster_plan["adapter"]["agents_source_commit"]) == 40
            azalea_plan = module.host_plan(matrix, "azalea", POLICY, "deadbeef")
            assert azalea_plan["confirmation"].startswith("certify:azalea:")
            assert azalea_plan["adapter"]["target_node"] == "daisy"
            assert azalea_plan["adapter"]["temporary_object_id"] == 9128
            assert azalea_plan["adapter"]["temporary_name"] == "azalea-cert"
            assert azalea_plan["adapter"]["production_ctid"] == 128
            assert azalea_plan["adapter"]["network_policy"] == "real-join"
            assert azalea_plan["adapter"]["os_template"] == "local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst"
            assert len(azalea_plan["adapter"]["content_source_ref"]) == 40
            assert len(azalea_plan["adapter"]["content_binary_sha256"]) == 64
            bellflower_plan = module.host_plan(matrix, "bellflower", POLICY, "deadbeef")
            assert bellflower_plan["confirmation"].startswith("certify:bellflower:")
            assert bellflower_plan["adapter"]["source_node"] == "crocus"
            assert bellflower_plan["adapter"]["source_vmid"] == 106
            assert bellflower_plan["adapter"]["temporary_object_id"] == 9116
            assert bellflower_plan["adapter"]["temporary_name"] == "bellflower-cert"
            assert bellflower_plan["adapter"]["production_ctid"] == 116
            assert bellflower_plan["adapter"]["network_policy"] == "real-join"
            assert len(bellflower_plan["adapter"]["matrix_source_commit"]) == 40
            assert len(bellflower_plan["adapter"]["setup_runtime_sha256"]) == 64
            assert len(bellflower_plan["adapter"]["synthetic_runtime_sha256"]) == 64
            calendula_plan = module.host_plan(matrix, "calendula", POLICY, "deadbeef")
            assert calendula_plan["confirmation"].startswith("certify:calendula:")
            assert calendula_plan["adapter"]["source_node"] == "crocus"
            assert calendula_plan["adapter"]["source_vmid"] == 106
            assert calendula_plan["adapter"]["temporary_object_id"] == 9110
            assert calendula_plan["adapter"]["temporary_name"] == "calendula-cert"
            assert calendula_plan["adapter"]["production_ctid"] == 110
            assert calendula_plan["adapter"]["go_toolchain"] == "go1.26.3"
            assert len(calendula_plan["adapter"]["reminderd_source_commit"]) == 40
            assert len(calendula_plan["adapter"]["reminderd_binary_sha256"]) == 64
            camellia_plan = module.host_plan(matrix, "camellia", POLICY, "deadbeef")
            assert camellia_plan["confirmation"].startswith("certify:camellia:")
            assert camellia_plan["adapter"]["source_node"] == "crocus"
            assert camellia_plan["adapter"]["source_vmid"] == 106
            assert camellia_plan["adapter"]["temporary_object_id"] == 9114
            assert camellia_plan["adapter"]["temporary_name"] == "camellia-cert"
            assert camellia_plan["adapter"]["production_ctid"] == 114
            assert camellia_plan["adapter"]["network_policy"] == "real-join"
            carnation_plan = module.host_plan(matrix, "carnation", POLICY, "deadbeef")
            assert carnation_plan["confirmation"].startswith("certify:carnation:")
            assert carnation_plan["adapter"]["source_node"] == "crocus"
            assert carnation_plan["adapter"]["source_vmid"] == 106
            assert carnation_plan["adapter"]["temporary_object_id"] == 9119
            assert carnation_plan["adapter"]["temporary_name"] == "carnation-cert"
            assert carnation_plan["adapter"]["production_ctid"] == 119
            assert len(carnation_plan["adapter"]["matrix_source_commit"]) == 40
            assert len(carnation_plan["adapter"]["setup_runtime_sha256"]) == 64
            assert len(carnation_plan["adapter"]["synthetic_runtime_sha256"]) == 64
            clover_plan = module.host_plan(matrix, "clover", POLICY, "deadbeef")
            assert clover_plan["confirmation"].startswith("certify:clover:")
            assert clover_plan["adapter"]["source_node"] == "crocus"
            assert clover_plan["adapter"]["source_vmid"] == 106
            assert clover_plan["adapter"]["temporary_object_id"] == 9115
            assert clover_plan["adapter"]["temporary_name"] == "clover-cert"
            assert clover_plan["adapter"]["production_ctid"] == 115
            assert len(clover_plan["adapter"]["cliproxyapi_sha256"]) == 64
            cosmos_plan = module.host_plan(matrix, "cosmos", POLICY, "deadbeef")
            assert cosmos_plan["confirmation"].startswith("certify:cosmos:")
            assert cosmos_plan["adapter"]["target_node"] == "daisy"
            assert cosmos_plan["adapter"]["temporary_object_id"] == 9127
            assert cosmos_plan["adapter"]["temporary_name"] == "cosmos-cert"
            assert cosmos_plan["adapter"]["production_ctid"] == 127
            assert len(cosmos_plan["adapter"]["oss_source_ref"]) == 40
            freesia_plan = module.host_plan(matrix, "freesia", POLICY, "deadbeef")
            assert freesia_plan["confirmation"].startswith("certify:freesia:")
            assert freesia_plan["adapter"]["target_node"] == "daisy"
            assert freesia_plan["adapter"]["temporary_object_id"] == 9125
            assert freesia_plan["adapter"]["temporary_name"] == "freesia-cert"
            assert freesia_plan["adapter"]["os_template"] == "local:vztmpl/debian-13-standard_13.6-1_amd64.tar.zst"
            assert freesia_plan["adapter"]["production_ctid"] == 125
            assert "@sha256:" in freesia_plan["adapter"]["dashboard_image"]
            dandelion_plan = module.host_plan(matrix, "dandelion", POLICY, "deadbeef")
            assert dandelion_plan["confirmation"].startswith("certify:dandelion:")
            assert dandelion_plan["adapter"]["target_node"] == "daisy"
            assert dandelion_plan["adapter"]["temporary_object_id"] == 9134
            assert dandelion_plan["adapter"]["temporary_name"] == "dandelion-cert"
            assert dandelion_plan["adapter"]["production_ctid"] == 134
            assert len(dandelion_plan["adapter"]["template_sha256"]) == 64
            dahlia_plan = module.host_plan(matrix, "dahlia", POLICY, "deadbeef")
            assert dahlia_plan["confirmation"].startswith("certify:dahlia:")
            assert dahlia_plan["adapter"]["target_node"] == "daisy"
            assert dahlia_plan["adapter"]["temporary_object_id"] == 9123
            assert dahlia_plan["adapter"]["temporary_name"] == "dahlia-cert"
            assert dahlia_plan["adapter"]["os_template"] == "local:vztmpl/debian-13-standard_13.6-1_amd64.tar.zst"
            assert dahlia_plan["adapter"]["production_ctid"] == 123
            assert len(dahlia_plan["adapter"]["imagia_source_ref"]) == 40
            state_dir = module.state_directory(POLICY)
            state_dir.mkdir(parents=True)
            (state_dir / "active-ledger.json").write_text(json.dumps({"host": "seedling", "status": "RUNNING"}))
            blocked = module.host_plan(matrix, "edelweiss", POLICY, "deadbeef")
            assert blocked["blocked_by_open_ledger"]
            (state_dir / "active-ledger.json").unlink()
        finally:
            if original is None:
                os.environ.pop("XDG_STATE_HOME", None)
            else:
                os.environ["XDG_STATE_HOME"] = original

        dry = run([str(RUNNER), "edelweiss", "dry-run"], env=env)
        assert dry.returncode == 0, dry.stderr
        assert "DRY RUN: no SSH" in dry.stdout
        assert not (temp_path / "state/infra/fleet-certification/active-ledger.json").exists()

        plan_json = temp_path / "plan.json"
        planned = run([str(PLANNER), "--root", str(ROOT), "--host", "acacia", "--output", str(plan_json)], env=env)
        assert planned.returncode == 0, planned.stderr
        confirmation = json.loads(plan_json.read_text())["confirmation"]
        refused = run([str(RUNNER), "acacia", "apply", confirmation], env=env)
        assert refused.returncode == 1
        assert "no reviewed adapter policy" in refused.stderr
        assert not (temp_path / "state/infra/fleet-certification/active-ledger.json").exists()

        state_dir = temp_path / "cleanup-state"
        state_dir.mkdir()
        ledger = state_dir / "active-ledger.json"
        ledger.write_text(
            json.dumps(
                {
                    "host": "edelweiss",
                    "status": "RUNNING",
                    "owned_resources": {
                        "proxmox_objects": [{"id": "vm:9901", "name": "edelweiss-cert"}],
                        "tailscale_devices": [{"id": "device-test-owned", "name": "edelweiss-1"}],
                        "secret_files": ["/tmp/edelweiss-secret"],
                    },
                }
            )
        )
        observed = temp_path / "observed.json"
        observed.write_text(
            json.dumps(
                {
                    "host": "edelweiss",
                    "resources": {
                        "proxmox_objects": [{"id": "vm:9901"}],
                        "tailscale_devices": [
                            {"id": "device-preexisting", "name": "edelweiss-1"},
                            {"id": "device-test-owned", "name": "different-display-name"},
                        ],
                        "secret_files": [],
                    },
                }
            )
        )
        dirty = run([str(CLEANUP), "--host", "edelweiss", "--ledger", str(ledger), "--observed-file", str(observed), "--state-dir", str(state_dir)])
        assert dirty.returncode == 1
        assert "device-test-owned" in dirty.stderr
        assert "device-preexisting" not in dirty.stderr

        observed.write_text(json.dumps({"host": "edelweiss", "resources": {"proxmox_objects": [], "tailscale_devices": [{"id": "device-preexisting", "name": "edelweiss-1"}], "secret_files": []}}))
        clean = run([str(CLEANUP), "--host", "edelweiss", "--ledger", str(ledger), "--observed-file", str(observed), "--mark-clean", "--state-dir", str(state_dir)])
        assert clean.returncode == 0, clean.stderr
        assert not ledger.exists()
        assert len(list((state_dir / "history").glob("*-edelweiss.json"))) == 1
        second = run([str(CLEANUP), "--host", "edelweiss", "--state-dir", str(state_dir)])
        assert second.returncode == 0
        assert "no active" in second.stdout

    source = RUNNER.read_text()
    assert "There is intentionally no all-host or parallel mode." in source
    assert "for HOST in" not in source
    assert "CERTIFICATION_LEDGER" in source
    assert POLICY["forbidden"]["nix_on_marigold"] is True
    assert POLICY["forbidden"]["direct_poppy_tailscale"] is True
    print("fleet certification harness tests passed")


if __name__ == "__main__":
    main()
