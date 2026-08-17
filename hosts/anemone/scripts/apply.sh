#!/usr/bin/env bash
set -euo pipefail
export COPYFILE_DISABLE=1

MODE="${1:-dry-run}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/anemone/services/mimifit"
# shellcheck disable=SC1091
source "$SERVICE_DIR/release.conf"
HOST="${MIMIFIT_HOST:-anemone}"
SOURCE_DIR="${MIMIFIT_SOURCE_DIR:-$HOME/c/mimifit}"
RELEASE_ID="${MIMIFIT_SOURCE_REF:0:12}-pb${POCKETBASE_VERSION}"
REMOTE_ARCHIVE="/tmp/mimifit-${RELEASE_ID}.tar.gz"

log() { printf '[anemone-apply] %s\n' "$*"; }
need() { command -v "$1" >/dev/null 2>&1 || { echo "missing required command: $1" >&2; exit 127; }; }

case "$MODE" in
  dry-run)
    cat <<EOF_PLAN
DRY RUN: deploy native MimiFit PocketBase to Anemone
  host:              $HOST
  source repository: $SOURCE_DIR
  source commit:     $MIMIFIT_SOURCE_REF
  PocketBase:        $POCKETBASE_VERSION ($POCKETBASE_LINUX_AMD64_ARCHIVE)
  release id:        $RELEASE_ID
  service:           mimifit-pocketbase.service
  bind:              127.0.0.1:8090 only
  persistent data:   /var/lib/mimifit/pb_data (preserved)
  publication:       none; Tailscale Serve remains disabled
  backup gate:       fresh encrypted Restic snapshot before release change
  S3 prerequisite:   /etc/mimifit/pocketbase-encryption.env must exist (0600)

Apply would verify the pinned Git commit and Linux archive checksum locally,
stage an immutable release, apply migrations explicitly, atomically switch the
current symlink, enable systemd, and run local-only health checks.

No SSH, download, package, service, Tailscale or data mutation was performed.
EOF_PLAN
    exit 0
    ;;
  apply) ;;
  *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;;
esac

for command in curl git sha256sum tailscale tar unzip; do need "$command"; done
[[ -d "$SOURCE_DIR/.git" ]] || { echo "missing MimiFit Git checkout: $SOURCE_DIR" >&2; exit 1; }
git -C "$SOURCE_DIR" cat-file -e "${MIMIFIT_SOURCE_REF}^{commit}" 2>/dev/null || {
  echo "MimiFit source commit is unavailable locally: $MIMIFIT_SOURCE_REF" >&2
  exit 1
}

work_dir="$(mktemp -d)"
cleanup() { rm -rf "$work_dir"; }
trap cleanup EXIT
mkdir -p "$work_dir/source" "$work_dir/bundle/release"

git -C "$SOURCE_DIR" archive "$MIMIFIT_SOURCE_REF" \
  apps/pocketbase/VERSION apps/pocketbase/checksums.sha256 apps/pocketbase/pb_migrations apps/pocketbase/pb_hooks \
  | tar -xf - -C "$work_dir/source"

[[ "$(tr -d '[:space:]' < "$work_dir/source/apps/pocketbase/VERSION")" = "$POCKETBASE_VERSION" ]] || {
  echo "source PocketBase VERSION does not match release.conf" >&2
  exit 1
}
grep -Fqx "$POCKETBASE_LINUX_AMD64_SHA256  $POCKETBASE_LINUX_AMD64_ARCHIVE" \
  "$work_dir/source/apps/pocketbase/checksums.sha256" || {
  echo "source Linux checksum does not match release.conf" >&2
  exit 1
}

archive="$work_dir/$POCKETBASE_LINUX_AMD64_ARCHIVE"
url="https://github.com/pocketbase/pocketbase/releases/download/v${POCKETBASE_VERSION}/${POCKETBASE_LINUX_AMD64_ARCHIVE}"
log "downloading and verifying PocketBase $POCKETBASE_VERSION Linux AMD64"
curl --fail --location --retry 3 --silent --show-error "$url" --output "$archive"
actual_sha="$(sha256sum "$archive" | awk '{print $1}')"
[[ "$actual_sha" = "$POCKETBASE_LINUX_AMD64_SHA256" ]] || {
  echo "PocketBase archive checksum mismatch: expected $POCKETBASE_LINUX_AMD64_SHA256, got $actual_sha" >&2
  exit 1
}
unzip -q "$archive" -d "$work_dir/pocketbase-archive"
[[ -f "$work_dir/pocketbase-archive/pocketbase" ]] || { echo "PocketBase executable missing from archive" >&2; exit 1; }

install -m 0755 "$work_dir/pocketbase-archive/pocketbase" "$work_dir/bundle/release/pocketbase"
cp -R "$work_dir/source/apps/pocketbase/pb_migrations" "$work_dir/bundle/release/pb_migrations"
cp -R "$work_dir/source/apps/pocketbase/pb_hooks" "$work_dir/bundle/release/pb_hooks"
printf '%s\n' "$POCKETBASE_VERSION" > "$work_dir/bundle/release/POCKETBASE_VERSION"
printf '%s\n' "$MIMIFIT_SOURCE_REF" > "$work_dir/bundle/release/SOURCE_REF"
printf '%s\n' "$RELEASE_ID" > "$work_dir/bundle/release/RELEASE_ID"
printf '%s\n' "$POCKETBASE_LINUX_AMD64_SHA256" > "$work_dir/bundle/release/ARCHIVE_SHA256"
install -m 0644 "$SERVICE_DIR/pocketbase.service" "$work_dir/bundle/mimifit-pocketbase.service"
find "$work_dir/bundle" -name '._*' -delete

[[ -f "$work_dir/bundle/release/pb_migrations/$MIMIFIT_AUTH_MIGRATION" ]] || {
  echo "required auth migration is missing from release" >&2
  exit 1
}
[[ -f "$work_dir/bundle/release/pb_migrations/$MIMIFIT_SPARSE_MEDIA_MIGRATION" ]] || {
  echo "required sparse catalogue/media migration is missing from release" >&2
  exit 1
}
[[ -f "$work_dir/bundle/release/pb_migrations/$MIMIFIT_ASSISTANT_PROPOSAL_MIGRATION" ]] || {
  echo "required assistant proposal migration is missing from release" >&2
  exit 1
}
[[ -f "$work_dir/bundle/release/pb_migrations/$MIMIFIT_ASSISTANT_CATALOG_MIGRATION" ]] || {
  echo "required assistant catalogue migration is missing from release" >&2
  exit 1
}
[[ -f "$work_dir/bundle/release/pb_migrations/$MIMIFIT_ROUTINE_CONFIRMATION_MIGRATION" ]] || {
  echo "required routine confirmation migration is missing from release" >&2
  exit 1
}
[[ ! -e "$work_dir/bundle/release/pb_migrations/1785167742_ownership_probe.js" ]] || {
  echo "refusing to deploy test-only ownership fixture migration" >&2
  exit 1
}

log "uploading candidate release to $HOST"
tar --no-xattrs -C "$work_dir/bundle" -czf - . | tailscale ssh "root@$HOST" "umask 077; cat > '$REMOTE_ARCHIVE'"

log "converging native systemd runtime"
tailscale ssh "root@$HOST" \
  "RELEASE_ID=$(printf '%q' "$RELEASE_ID") PB_VERSION=$(printf '%q' "$POCKETBASE_VERSION") SOURCE_REF=$(printf '%q' "$MIMIFIT_SOURCE_REF") AUTH_MIGRATION=$(printf '%q' "$MIMIFIT_AUTH_MIGRATION") SPARSE_MEDIA_MIGRATION=$(printf '%q' "$MIMIFIT_SPARSE_MEDIA_MIGRATION") ASSISTANT_PROPOSAL_MIGRATION=$(printf '%q' "$MIMIFIT_ASSISTANT_PROPOSAL_MIGRATION") ASSISTANT_CATALOG_MIGRATION=$(printf '%q' "$MIMIFIT_ASSISTANT_CATALOG_MIGRATION") ROUTINE_CONFIRMATION_MIGRATION=$(printf '%q' "$MIMIFIT_ROUTINE_CONFIRMATION_MIGRATION") REMOTE_ARCHIVE=$(printf '%q' "$REMOTE_ARCHIVE") bash -s" <<'REMOTE'
set -euo pipefail

service="mimifit-pocketbase.service"
release_root="/opt/mimifit/releases"
target="$release_root/$RELEASE_ID"
current_link="/opt/mimifit/current"
data_root="/var/lib/mimifit"
data_dir="$data_root/pb_data"

if ! command -v sqlite3 >/dev/null 2>&1; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update >/dev/null
  apt-get install -y --no-install-recommends sqlite3 ca-certificates >/dev/null
fi

if ! id mimifit >/dev/null 2>&1; then
  useradd --system --user-group --home-dir "$data_root" --shell /usr/sbin/nologin mimifit
fi
install -d -o root -g root -m 0755 /opt/mimifit "$release_root"
install -d -o mimifit -g mimifit -m 0700 "$data_root" "$data_dir"

previous="$(readlink -f "$current_link" 2>/dev/null || true)"
release_change=0
if [[ -n "$previous" && "$previous" != "$target" && -s "$data_dir/data.db" ]]; then
  release_change=1
fi

unpack="$(mktemp -d /opt/mimifit/.deploy.XXXXXX)"
trap 'rm -rf "$unpack"; rm -f "$REMOTE_ARCHIVE"' EXIT
tar -xzf "$REMOTE_ARCHIVE" -C "$unpack"

candidate="$unpack/release"
if find "$unpack" -name '._*' -print -quit | grep -q .; then
  echo "refusing release archive containing AppleDouble metadata files" >&2
  exit 1
fi
[[ "$($candidate/pocketbase --version)" = "pocketbase version $PB_VERSION" ]]
grep -qx "$SOURCE_REF" "$candidate/SOURCE_REF"
grep -qx "$RELEASE_ID" "$candidate/RELEASE_ID"
[[ -f "$candidate/pb_migrations/$AUTH_MIGRATION" ]]
[[ -f "$candidate/pb_migrations/$SPARSE_MEDIA_MIGRATION" ]]
[[ -f "$candidate/pb_migrations/$ASSISTANT_PROPOSAL_MIGRATION" ]]
[[ -f "$candidate/pb_migrations/$ASSISTANT_CATALOG_MIGRATION" ]]
[[ -f "$candidate/pb_migrations/$ROUTINE_CONFIRMATION_MIGRATION" ]]
[[ ! -e "$candidate/pb_migrations/1785167742_ownership_probe.js" ]]
[[ ! -e "$candidate/pb_migrations/1785167743_operational_fixtures.js" ]]

if [[ "$release_change" = 1 ]]; then
  backup_service="mimifit-restic-backup.service"
  systemctl is-enabled --quiet mimifit-restic-backup.timer || {
    echo "refusing release change: encrypted backup timer is not enabled" >&2
    exit 1
  }
  systemctl is-active --quiet mimifit-restic-backup.timer || {
    echo "refusing release change: encrypted backup timer is not active" >&2
    exit 1
  }
  if systemctl is-active --quiet "$backup_service"; then
    echo "refusing release change: a backup is already running" >&2
    exit 1
  fi
  previous_snapshot="$(jq -r '.id // ""' /var/lib/mimifit-backup/last-success.json 2>/dev/null || true)"
  systemctl start "$backup_service"
  [[ "$(systemctl show -p Result --value "$backup_service")" = success ]]
  current_snapshot="$(jq -er '.id' /var/lib/mimifit-backup/last-success.json)"
  [[ -n "$current_snapshot" && "$current_snapshot" != "$previous_snapshot" ]] || {
    echo "refusing release change: pre-upgrade backup did not create a fresh snapshot" >&2
    exit 1
  }
fi

if [[ ! -d "$target" ]]; then
  chown -R root:root "$candidate"
  find "$candidate" -type d -exec chmod 0755 {} +
  find "$candidate" -type f -exec chmod 0644 {} +
  chmod 0755 "$candidate/pocketbase"
  mv "$candidate" "$target"
else
  grep -qx "$SOURCE_REF" "$target/SOURCE_REF"
  grep -qx "$PB_VERSION" "$target/POCKETBASE_VERSION"
fi

was_active=0
if systemctl is-active --quiet "$service"; then
  was_active=1
  systemctl stop "$service"
fi

rollback() {
  if [[ -n "$previous" && -d "$previous" ]]; then
    ln -sfn "$previous" /opt/mimifit/.current.rollback
    mv -Tf /opt/mimifit/.current.rollback "$current_link"
    systemctl restart "$service" || true
  elif [[ "$was_active" = 1 ]]; then
    systemctl restart "$service" || true
  else
    systemctl stop "$service" >/dev/null 2>&1 || true
    rm -f "$current_link"
  fi
}

rollback_armed=1
trap 'status=$?; if [[ "$rollback_armed" = 1 ]]; then rollback; fi; exit "$status"' ERR

[[ -s /etc/mimifit/pocketbase-encryption.env ]] || {
  rollback
  echo "missing PocketBase encryption environment; run the approved S3 secret sync first" >&2
  exit 1
}
[[ "$(stat -c '%U:%G:%a' /etc/mimifit/pocketbase-encryption.env)" = "root:root:600" ]] || {
  rollback
  echo "PocketBase encryption environment must be root:root mode 0600" >&2
  exit 1
}
# shellcheck disable=SC1091
source /etc/mimifit/pocketbase-encryption.env
export MIMIFIT_POCKETBASE_ENCRYPTION_KEY
[[ ${#MIMIFIT_POCKETBASE_ENCRYPTION_KEY} = 32 ]]

if ! runuser -u mimifit -- env MIMIFIT_POCKETBASE_ENCRYPTION_KEY="$MIMIFIT_POCKETBASE_ENCRYPTION_KEY" "$target/pocketbase" migrate up \
  --dir="$data_dir" \
  --migrationsDir="$target/pb_migrations" \
  --hooksDir="$target/pb_hooks" \
  --automigrate=false \
  --encryptionEnv=MIMIFIT_POCKETBASE_ENCRYPTION_KEY \
  --dev=false >/dev/null; then
  rollback
  echo "PocketBase migration failed; previous service restored when available" >&2
  exit 1
fi

# Prevent PocketBase from emitting a short-lived first-run installer token on
# every start. This sealed placeholder has a random discarded password and is
# replaced by the real recovery account only immediately before personal-data cutover.
non_installer_count="$(sqlite3 "$data_dir/data.db" "SELECT count(*) FROM _superusers WHERE email != '__pbinstaller@example.com';")"
if [[ "$non_installer_count" = 0 ]]; then
  bootstrap_password="Aa9!$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')"
  if ! runuser -u mimifit -- env MIMIFIT_POCKETBASE_ENCRYPTION_KEY="$MIMIFIT_POCKETBASE_ENCRYPTION_KEY" "$target/pocketbase" superuser upsert \
    bootstrap-disabled@example.invalid "$bootstrap_password" \
    --dir="$data_dir" \
    --migrationsDir="$target/pb_migrations" \
    --hooksDir="$target/pb_hooks" \
    --automigrate=false \
    --encryptionEnv=MIMIFIT_POCKETBASE_ENCRYPTION_KEY \
    --dev=false >/dev/null; then
    unset bootstrap_password
    rollback
    echo "failed to seal the PocketBase installer superuser" >&2
    exit 1
  fi
  unset bootstrap_password
fi
[[ "$(sqlite3 "$data_dir/data.db" "SELECT count(*) FROM _superusers WHERE email != '__pbinstaller@example.com';")" -ge 1 ]]
[[ "$(sqlite3 "$data_dir/data.db" "SELECT count(*) FROM _superusers WHERE email = '__pbinstaller@example.com';")" = 0 ]]

install -m 0644 "$unpack/mimifit-pocketbase.service" "/etc/systemd/system/$service"
ln -sfn "$target" /opt/mimifit/.current.new
mv -Tf /opt/mimifit/.current.new "$current_link"
systemctl daemon-reload
systemctl enable "$service" >/dev/null

if ! systemctl restart "$service"; then
  rollback
  echo "PocketBase service restart failed; previous release restored when available" >&2
  exit 1
fi

healthy=0
for _ in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:8090/api/health >/dev/null 2>&1; then
    healthy=1
    break
  fi
  sleep 0.5
done
if [[ "$healthy" != 1 ]]; then
  journalctl -u "$service" -n 80 --no-pager >&2 || true
  rollback
  echo "PocketBase health check failed; previous release restored when available" >&2
  exit 1
fi

rollback_armed=0
trap - ERR
rm -rf "$unpack"
rm -f "$REMOTE_ARCHIVE"
trap - EXIT
REMOTE

"$SERVICE_DIR/check.sh"
log "PocketBase $POCKETBASE_VERSION is active on loopback only; no Tailscale service was published"
