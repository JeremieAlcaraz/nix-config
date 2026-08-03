#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORKFLOW="$ROOT/.gitea/workflows/inventory-guardrails.yml"
FULL_WORKFLOW="$ROOT/.gitea/workflows/inventory-guardrails-full.yml"
INSTALLER="$ROOT/.gitea/workflows/scripts/install-inventory-tools.sh"
RUNNER="$ROOT/scripts/inventory/run-guardrails.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# The checked-in static matrix is derived from the runner's host ownership and
# must include every host owner exactly once.
"$RUNNER" --profile full --list |
  awk -F '\t' '$1 == "host" {print $2}' | sort -u >"$tmp/expected-hosts"
yq -r '.jobs.adapter.strategy.matrix.host[]' "$WORKFLOW" | sort >"$tmp/workflow-hosts"
cmp -s "$tmp/expected-hosts" "$tmp/workflow-hosts" || {
  echo 'Gitea adapter matrix drifted from run-guardrails host ownership' >&2
  diff -u "$tmp/expected-hosts" "$tmp/workflow-hosts" >&2 || true
  exit 1
}
[[ "$(wc -l <"$tmp/workflow-hosts" | tr -d ' ')" -eq "$(sort -u "$tmp/workflow-hosts" | wc -l | tr -d ' ')" ]]

[[ "$(yq -r '.jobs.adapter.strategy."fail-fast"' "$WORKFLOW")" == false ]]
for covered_path in '.gitea/workflows/scripts/**' 'tests/backups/**' 'tests/repository/**'; do
  [[ "$(grep -Fc -- "- $covered_path" "$WORKFLOW")" -eq 2 ]] || {
    echo "inventory workflow must trigger on push and pull request for $covered_path" >&2
    exit 1
  }
done
grep -Fq 'run-guardrail-budget.sh quick 60 artifacts/quick' "$WORKFLOW"
grep -Fq 'run-guardrail-budget.sh host 180' "$WORKFLOW"
grep -Fq 'run-guardrail-budget.sh full 480 /tmp/inventory-full' "$FULL_WORKFLOW"
grep -Fq 'path: /tmp/inventory-full' "$FULL_WORKFLOW"
if grep -Fq 'artifacts/full' "$FULL_WORKFLOW"; then
  echo 'full workflow artifacts must remain outside the Git worktree' >&2
  exit 1
fi
grep -Fq 'GUARDRAIL_WORKERS: "4"' "$FULL_WORKFLOW"

# A single-runner backend means overlapping runs on the same ref queue up
# instead of executing in parallel; cancel superseded runs so a burst of
# merges does not pin the shared runner behind stale work.
[[ "$(yq -r '.concurrency.group' "$WORKFLOW")" == 'inventory-guardrails-${{ github.ref }}' ]]
[[ "$(yq -r '.concurrency["cancel-in-progress"]' "$WORKFLOW")" == true ]]
grep -Fq 'actions/upload-artifact@v3' "$WORKFLOW"
grep -Fq 'actions/upload-artifact@v3' "$FULL_WORKFLOW"
if grep -Fq 'actions/upload-artifact@v4' "$WORKFLOW" "$FULL_WORKFLOW"; then
  echo 'Gitea 1.26 does not support upload-artifact v4' >&2
  exit 1
fi
grep -Fq 'if: always()' "$WORKFLOW"
grep -Fq 'if: always()' "$FULL_WORKFLOW"

# Full is an explicit milestone workflow, not an automatic duplicate of every
# quick+matrix pull request run.
[[ "$(yq -r '.on | has("workflow_dispatch")' "$FULL_WORKFLOW")" == true ]]
[[ "$(yq -r '.on | has("push")' "$FULL_WORKFLOW")" == false ]]
[[ "$(yq -r '.on | has("pull_request")' "$FULL_WORKFLOW")" == false ]]

# Tool versions remain pinned and shared by every job.
grep -Fq 'yq/releases/download/v4.48.2' "$INSTALLER"
grep -Fq 'just/releases/download/1.40.0' "$INSTALLER"
[[ "$(grep -Fc 'astral-sh/setup-uv@v6' "$WORKFLOW")" -eq 3 ]]
[[ "$(grep -Fc 'version: "0.9.7"' "$WORKFLOW")" -eq 3 ]]
grep -Fq 'astral-sh/setup-uv@v6' "$FULL_WORKFLOW"
grep -Fq 'version: "0.9.7"' "$FULL_WORKFLOW"
[[ "$(grep -Fc 'actions/setup-go@v5' "$WORKFLOW")" -eq 1 ]]
grep -Fq "if: matrix.host == 'calendula'" "$WORKFLOW"
grep -Fq 'go-version: "1.26.3"' "$WORKFLOW"
grep -Fq 'cache: false' "$WORKFLOW"
grep -Fq 'actions/setup-go@v5' "$FULL_WORKFLOW"
grep -Fq 'go-version: "1.26.3"' "$FULL_WORKFLOW"
grep -Fq 'cache: false' "$FULL_WORKFLOW"

# Mandatory CI remains offline; these workflow surfaces must never introduce
# infrastructure mutation commands.
if rg -n '(ssh|pvesh|pct[[:space:]]+(create|start|stop|destroy|set)|qm[[:space:]]+(clone|start|stop|destroy|set)|tailscale[[:space:]]+(up|login|set|serve)|ntn[[:space:]])' \
  "$WORKFLOW" "$FULL_WORKFLOW" "$INSTALLER"; then
  echo 'inventory CI workflow contains a live infrastructure command' >&2
  exit 1
fi

"$ROOT/tests/inventory/test-guardrail-budget.sh"
echo 'Guardrail CI workflow tests passed'
