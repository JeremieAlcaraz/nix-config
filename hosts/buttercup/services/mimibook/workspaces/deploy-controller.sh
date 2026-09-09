#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INFRA_ROOT="$(cd "$ROOT/../../../../.." && pwd)"
MIMIBOOK_REPO="${MIMIBOOK_REPO:-$HOME/c/mimibook}"
REMOTE_HOST="${BUTTERCUP_TAILSCALE_TARGET:-root@buttercup}"
REMOTE_STAGE=/tmp/mimibook-workspace-controller-stage

case "$MODE" in
  dry-run|apply) ;;
  *) echo "Usage: deploy-controller.sh [dry-run|apply] [buttercup]" >&2; exit 2 ;;
esac
"$ROOT/install-controller.sh" dry-run
[[ "$MODE" == dry-run ]] && exit 0
[[ "$CONFIRMATION" == buttercup ]] || { echo "exact confirmation required: apply buttercup" >&2; exit 2; }
[[ -d "$MIMIBOOK_REPO/.git" ]] || { echo "missing Mimibook Git checkout: $MIMIBOOK_REPO" >&2; exit 1; }
[[ -z "$(git -C "$MIMIBOOK_REPO" status --porcelain)" ]] || { echo "Mimibook checkout must be clean" >&2; exit 1; }
[[ "$(git -C "$MIMIBOOK_REPO" branch --show-current)" == main ]] || { echo "Mimibook checkout must be on main" >&2; exit 1; }
git -C "$MIMIBOOK_REPO" fetch origin
[[ "$(git -C "$MIMIBOOK_REPO" rev-parse HEAD)" == "$(git -C "$MIMIBOOK_REPO" rev-parse origin/main)" ]] || {
  echo "Mimibook main must match origin/main before workspace bootstrap" >&2
  exit 1
}
[[ -z "$(git -C "$INFRA_ROOT" status --porcelain)" ]] || { echo "Infra checkout must be clean before remote apply" >&2; exit 1; }
[[ "$(git -C "$INFRA_ROOT" rev-parse HEAD)" == "$(git -C "$INFRA_ROOT" rev-parse origin/main)" ]] || {
  echo "Infra HEAD must be pushed before remote apply" >&2
  exit 1
}

temporary="$(mktemp -d)"
cleanup() { rm -rf "$temporary"; }
trap cleanup EXIT
git -C "$MIMIBOOK_REPO" bundle create "$temporary/mimibook.bundle" refs/heads/main
git -C "$MIMIBOOK_REPO" bundle verify "$temporary/mimibook.bundle" >/dev/null
COPYFILE_DISABLE=1 tar -C "$ROOT" -czf "$temporary/controller.tar.gz" \
  controller.py config.json git-askpass.sh check-controller.sh install-controller.sh mimibook-workspace-controller.service

payload="$temporary/workspace-controller-payload.tar.gz"
tar -C "$temporary" -czf "$payload" controller.tar.gz mimibook.bundle
payload_sha256="$(shasum -a 256 "$payload" | awk '{print $1}')"
split -b 4m "$payload" "$temporary/payload-part-"

tailscale ssh "$REMOTE_HOST" "rm -rf '$REMOTE_STAGE'; install -d -m 0700 '$REMOTE_STAGE'; : > '$REMOTE_STAGE/payload.tar.gz'"
for part in "$temporary"/payload-part-*; do
  tailscale ssh "$REMOTE_HOST" "cat >> '$REMOTE_STAGE/payload.tar.gz'" < "$part"
done
tailscale ssh "$REMOTE_HOST" "set -euo pipefail; echo '$payload_sha256  $REMOTE_STAGE/payload.tar.gz' | sha256sum -c -; tar -xzf '$REMOTE_STAGE/payload.tar.gz' -C '$REMOTE_STAGE'; tar -xzf '$REMOTE_STAGE/controller.tar.gz' -C '$REMOTE_STAGE'; chmod 0755 '$REMOTE_STAGE/install-controller.sh'; '$REMOTE_STAGE/install-controller.sh' apply '$REMOTE_STAGE/mimibook.bundle' buttercup; rm -rf '$REMOTE_STAGE'"
