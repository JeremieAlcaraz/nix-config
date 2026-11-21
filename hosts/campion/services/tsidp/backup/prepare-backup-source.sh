#!/usr/bin/env bash
# Builds a stable, checksummed copy of the tsidp state for Restic.
# The live service is never stopped: the copy is retried until the source
# manifest is identical before and after copying.
set -euo pipefail
umask 077

live=/var/lib/tsidp
stage_root=/var/lib/tsidp-backup
destination="$stage_root/source"

[[ $(id -u) == 0 ]]
[[ -d "$live" && ! -L "$live" ]]
[[ -s "$live/tailscaled.state" ]] || { echo "tsidp identity state is absent" >&2; exit 1; }
install -d -m 0700 -o root -g root "$stage_root"

manifest() {
  (cd "$1" && find . -type f ! -name 'tailscaled.log*' -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum)
}

work="$(mktemp -d "$stage_root/.stage.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT
stable=0
for _ in 1 2 3 4 5; do
  rm -rf -- "$work/state"
  mkdir -m 0700 "$work/state"
  before="$(manifest "$live")"
  cp -a "$live/." "$work/state/"
  find "$work/state" -maxdepth 1 -type f -name 'tailscaled.log*' -delete
  after="$(manifest "$live")"
  copied="$(manifest "$work/state")"
  if [[ -n "$before" && "$before" == "$after" && "$after" == "$copied" ]]; then
    stable=1
    break
  fi
  sleep 2
done
[[ "$stable" == 1 ]] || { echo "tsidp state kept changing during copy" >&2; exit 1; }

jq empty "$work/state/tailscaled.state"
for json in "$work/state"/oidc-*.json; do
  [[ -e "$json" ]] || continue
  jq empty "$json"
done
printf '%s\n' "$copied" > "$work/SHA256SUMS"
chmod 0600 "$work/SHA256SUMS"

previous="$stage_root/.previous"
rm -rf -- "$previous"
[[ ! -e "$destination" ]] || mv -- "$destination" "$previous"
mv -- "$work" "$destination"
trap - EXIT
rm -rf -- "$previous"
printf 'tsidp backup source prepared: %s files\n' "$(wc -l < "$destination/SHA256SUMS")"
