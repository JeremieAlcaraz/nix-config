#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT/scripts/inventory/guardrail-runner-lib.sh"
# shellcheck disable=SC1091
source "$ROOT/scripts/inventory/guardrail-parallel-lib.sh"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

cat >"$tmp/job.sh" <<'JOB'
#!/usr/bin/env bash
set -euo pipefail
owner="$1" mode="$2" evidence="$3"
[[ "$TMPDIR" == *"/jobs/$owner/tmp" ]]
[[ "$XDG_STATE_HOME" == *"/jobs/$owner/state" ]]
printf '%s\t%s\t%s\n' "$owner" "$TMPDIR" "$XDG_STATE_HOME" >"$evidence/$owner.env"
touch "$evidence/$owner.running"
running_count="$(find "$evidence" -name '*.running' | wc -l | tr -d ' ')"
printf '%s\n' "$running_count" >>"$evidence/concurrency.counts"
/bin/sleep 0.4
rm -f "$evidence/$owner.running"
printf '%s\n' "$owner" >"$evidence/$owner.done"
[[ "$mode" != fail ]] || exit 7
JOB
chmod +x "$tmp/job.sh"

make_manifests() {
  local dir="$1" failing="${2:-none}" owner mode
  mkdir -p "$dir"
  for owner in alpha beta gamma delta; do
    mode=pass
    [[ "$owner" != "$failing" ]] || mode=fail
    {
      printf '%q ' "$tmp/job.sh" "$owner" "$mode" "$tmp/evidence"
      printf '\n'
    } >"$dir/$owner.commands"
  done
}

run_parallel_case() {
  local name="$1" workers="$2" failing="${3:-none}"
  local root="$tmp/$name" manifests jobs results
  manifests="$root/manifests"
  jobs="$root/jobs"
  results="$root/results.jsonl"
  mkdir -p "$root" "$tmp/evidence"
  : >"$results"
  rm -f "$tmp/evidence"/*
  make_manifests "$manifests" "$failing"
  local start end status=0
  start="$(python3 "$ROOT/scripts/inventory/monotonic-clock.py")"
  guardrail_run_parallel_manifests "$manifests" "$jobs" "$results" "$workers" >"$root/console.log" 2>&1 || status=$?
  end="$(python3 "$ROOT/scripts/inventory/monotonic-clock.py")"
  printf '%s\t%s\n' "$status" "$(awk -v a="$start" -v b="$end" 'BEGIN {printf "%.3f", b-a}')"
}

read -r serial_status serial_duration < <(run_parallel_case serial 1)
[[ "$serial_status" -eq 0 ]]
# Four sequential 0.4s fixtures must include their sleep time, not a difference
# between process-local Python clock origins.
awk -v duration="$serial_duration" 'BEGIN {exit !(duration >= 1.6)}'
[[ "$(jq -s 'length' "$tmp/serial/results.jsonl")" -eq 4 ]]
[[ "$(jq -s '[.[].status] | unique == ["PASS"]' "$tmp/serial/results.jsonl")" == true ]]

read -r parallel_status parallel_duration < <(run_parallel_case parallel 4)
[[ "$parallel_status" -eq 0 ]]
awk -v duration="$parallel_duration" 'BEGIN {exit !(duration >= 0.4)}'
[[ "$(jq -s 'length' "$tmp/parallel/results.jsonl")" -eq 4 ]]
max_concurrency="$(sort -nr "$tmp/evidence/concurrency.counts" | head -1)"
(( max_concurrency >= 2 )) || { echo 'four-worker run did not overlap fixture jobs' >&2; exit 1; }

# Every owner receives isolated state and temp roots.
[[ "$(cut -f2 "$tmp/evidence"/*.env | sort -u | wc -l | tr -d ' ')" -eq 4 ]]
[[ "$(cut -f3 "$tmp/evidence"/*.env | sort -u | wc -l | tr -d ' ')" -eq 4 ]]

read -r failure_status _ < <(run_parallel_case failure 4 beta)
[[ "$failure_status" -eq 1 ]]
[[ "$(find "$tmp/evidence" -name '*.done' | wc -l | tr -d ' ')" -eq 4 ]]
[[ "$(jq -s '[.[] | select(.status == "FAIL")] | length' "$tmp/failure/results.jsonl")" -eq 1 ]]
[[ "$(jq -s '[.[] | select(.status == "PASS")] | length' "$tmp/failure/results.jsonl")" -eq 3 ]]

if guardrail_run_parallel_manifests "$tmp/parallel/manifests" "$tmp/too-many" "$tmp/too-many.jsonl" 5 >/dev/null 2>&1; then
  echo 'parallel guardrail accepted more than four workers' >&2
  exit 1
fi

echo "Guardrail parallel tests passed (serial=${serial_duration}s parallel=${parallel_duration}s)"
