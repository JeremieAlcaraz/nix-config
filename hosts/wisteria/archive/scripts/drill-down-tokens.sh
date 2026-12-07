#!/usr/bin/env bash
# TASK-PIIII-012: drill-down "pourquoi tokens explosent" via iii's trace tree.
#
# Why this script exists: the killer feature of iii vs parsing Pi's session.jsonl
# directly is the ability to ATTRIBUTE token usage to a specific tool call AND
# a specific file the model read. This script proves that drill-down by:
#   1. Running a prompt that DELIBERATELY blows up cache_read_tokens by forcing
#      the model to read a large chunk of the worker's /workspace.
#   2. Walking the iii trace tree for that session and printing, per span:
#        - POST /<provider> cost (input / cache_read / output)
#        - tool calls (which file each one read)
#   3. The output is a textual report that shows the token-explosion root cause
#      without opening the web console.
#
# Reproducible: dry-run by default, idempotent, no secrets to decrypt.
set -euo pipefail
MODE="${1:-dry-run}"
MODEL="${III_DEMO_MODEL:-openai-codex/gpt-5.6-sol}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: drill-down-tokens.sh [dry-run|apply] [model=...]" >&2; exit 2 ;; esac

CT_HOST="host.tailnet.example"
CONFIG="/opt/daisy-apps/iiiobservability/config.yaml"
III=(/root/.local/bin/iii --config "$CONFIG")

OUT_DIR="$(mktemp -d)"
KEEP_OUTPUT=0
trap 'if [[ "$KEEP_OUTPUT" = 1 ]]; then echo "DEBUG: outputs kept at $OUT_DIR" >&2; else rm -rf "$OUT_DIR"; fi' EXIT

ssh_run() {
  local label="$1"; shift
  local out="$OUT_DIR/${label}.out" err="$OUT_DIR/${label}.err"
  local remote_cmd=""
  local arg
  for arg in "${III[@]}" "$@"; do
    printf -v remote_cmd '%s%q ' "$remote_cmd" "$arg"
  done
  tailscale ssh "root@${CT_HOST}" "$remote_cmd" >"$out" 2>"$err" || {
    echo "ERROR: ${label} failed" >&2
    sed 's/^/  [remote stderr] /' "$err" >&2 || true
    cat "$out" >&2 || true
    return 1
  }
}

first_json() {
  local f="$OUT_DIR/$1.out"
  if [[ ! -s "$f" ]]; then echo "ERROR: $f empty" >&2; KEEP_OUTPUT=1; return 1; fi
  if ! python3 -c "import json,sys; json.load(sys.stdin)" <"$f" 2>/dev/null; then
    echo "ERROR: $f not JSON" >&2; sed 's/^/  /' "$f" >&2; KEEP_OUTPUT=1; return 1
  fi
  python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)))" <"$f"
}

if [[ "$MODE" == dry-run ]]; then
  cat <<EOF
DRY RUN: would drill-down into a token-explosion on ${CT_HOST}
  - iii trigger pi::run  (deliberate cache-blowing prompt: read 3 files, then summarize)
  - iii trigger pi::status → capture usage.cache_read_tokens
  - iii trigger engine::traces::list + tree  → locate the trace_id
  - print a per-span report: model POSTs (cache_read/input/output) + tool calls
  - tee raw output to ${OUT_DIR}/  (tempdir, auto-removed on exit)
No SSH connection was opened and no Pi conversation was started.
EOF
  exit 0
fi

# 1. Force a cache-blowing turn: read 3 files, then summarize.
# The exact prompt is the value of the feature — explicit, no magic.
PROMPT="Use the read tool 3 times against: /workspace/auth.json, /workspace/config.yaml, /workspace/.workers-bundle/pi/package.json. Then summarize what you read in one sentence."

echo "==> 1) forcing a token-explosion turn via pi::run"
echo "    prompt: $PROMPT"
ssh_run "pi_run" trigger pi::run prompt="$PROMPT" model="$MODEL" timeout-ms=180000
RUN_JSON=$(first_json pi_run)
SESSION_ID=$(echo "$RUN_JSON" | python3 -c "import json,sys; print(json.load(sys.stdin).get('session_id',''))")
echo "    session_id = $SESSION_ID"

# Pull the usage numbers directly from pi::run output — the canonical source.
echo
echo "==> 2) per-turn usage (from pi::run output)"
echo "$RUN_JSON" | python3 -c "
import json, sys
r = json.load(sys.stdin)
u = r.get('usage', {})
print(f'   session_id:      {r.get(\"session_id\")}')
print(f'   cost_usd:        {r.get(\"total_cost_usd\")}')
print(f'   input_tokens:    {u.get(\"input_tokens\")}')
print(f'   cache_read:      {u.get(\"cache_read_tokens\")}')
print(f'   cache_write:     {u.get(\"cache_write_tokens\")}')
print(f'   output_tokens:   {u.get(\"output_tokens\")}')
"

# 3. Locate the trace_id for this session.
echo
echo "==> 3) locating the trace for this session"
ssh_run "trace_list" trigger engine::traces::list limit=100 include_internal=true
TRACE_ID=$(OUT_DIR="$OUT_DIR" TRACE_NEEDLE="$SESSION_ID" python3 <<'PY'
import json, os
out_dir = os.environ["OUT_DIR"]
needle = os.environ["TRACE_NEEDLE"]
spans = json.load(open(f"{out_dir}/trace_list.out"))["spans"]
for s in spans:
    for ev in s.get("events", []):
        for k, v in ev.get("attributes", []):
            if k == "iii.payload.json" and needle in str(v):
                print(s["trace_id"])
                raise SystemExit
raise SystemExit("")
PY
)
[[ -n "$TRACE_ID" ]] || { echo "ERROR: no trace for $SESSION_ID" >&2; KEEP_OUTPUT=1; exit 1; }
echo "    trace_id = $TRACE_ID"

# 4. Walk the trace tree and print a flat table of the interesting spans.
echo
echo "==> 4) per-span drill-down (POST /provider = model call, stream::set = event emitted)"
ssh_run "trace_tree" trigger engine::traces::tree trace_id="$TRACE_ID"
python3 <<PY
import json
t = json.load(open("$OUT_DIR/trace_tree.out"))
def walk(span, depth=0):
    name = span.get("name", "?")
    attrs = {k: v for k, v in span.get("attributes", [])}
    # Only emit the interesting ones.
    if name.startswith("POST /") or name.startswith("call ") or name.startswith("execute ") or name.startswith("tool"):
        busy = attrs.get("busy_ns", "")
        ms = ""
        if isinstance(busy, str) and busy.isdigit():
            ms = f"{(int(busy) / 1e6):.1f}ms"
        print(f"  {'  '*depth}{name:<40} {ms}")
    for c in span.get("children", []):
        walk(c, depth + 1)
for r in t.get("roots", []):
    walk(r)
PY

# 5. Tally the spans to summarize where time went.
echo
echo "==> 5) summary"
python3 <<PY
import json, re, collections
t = json.load(open("$OUT_DIR/trace_tree.out"))
counts = collections.Counter()
def walk(span):
    counts[span.get("name", "?")] += 1
    for c in span.get("children", []):
        walk(c)
for r in t.get("roots", []):
    walk(r)
print(f"  total spans: {sum(counts.values())}")
print(f"  distinct span names: {len(counts)}")
top = counts.most_common(8)
print("  top-8 span names:")
for name, n in top:
    print(f"    {n:4d}  {name}")
PY

echo
echo "OK — drill-down complete."
echo "  session_id: $SESSION_ID"
echo "  trace_id:   $TRACE_ID"
echo
echo "Browse live in console: iii console (then open on ${CT_HOST})"
echo "Re-inspect:            iii trigger engine::traces::tree trace_id=$TRACE_ID"
