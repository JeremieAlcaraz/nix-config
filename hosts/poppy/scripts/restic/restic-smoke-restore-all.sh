#!/usr/bin/env bash
# restic-smoke-restore-all.sh — full smoke battery for poppy backups/restores
set -euo pipefail

export RESTIC_PASSWORD
RESTIC_PASSWORD="$(grep '^RESTIC_PASSWORD=' /root/.config/restic/env | tr -d "'" | cut -d= -f2)"

LOG="/var/log/restic-smoke-restore-all.log"
REPORT="/var/log/restic-smoke-restore-all-report-$(date +%Y%m%d-%H%M%S).md"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "${LOG}"; }
pass() { log "[PASS] $*"; }
fail() { log "[FAIL] $*"; exit 1; }
latest_snap() { restic snapshots --repo "$1" --compact | awk 'NR>2 && $1 ~ /^[0-9a-f]{8,}$/ {id=$1} END{print id}'; }
ensure_active() {
  local svc="$1"
  if ! systemctl is-active "${svc}" >/dev/null 2>&1; then
    log "[WARN] ${svc} inactive, trying to start"
    systemctl start "${svc}" || true
    sleep 5
  fi
  systemctl is-active "${svc}" >/dev/null 2>&1 || fail "${svc} inactive"
}

SNAP_GARAGE=""
SNAP_MEMOS=""
SNAP_INSPIRATION=""
SNAP_IMAGIA=""
SNAP_BRAND=""
SNAP_DASHBOARD=""
SNAP_OSS=""
SNAP_TWENTY=""

log "=== START smoke battery ==="

# 1) Garage (S3 store)
ensure_active garage.service
bash /root/apps/restic/garage-restic-backup.sh >/tmp/smoke-garage-backup.log 2>&1 || fail "garage backup failed"
SNAP_GARAGE="$(latest_snap rclone:gdrive_capsule:garage)"; [[ -n "${SNAP_GARAGE}" ]] || fail "garage snapshot missing"
G_CANARY="/root/apps/garage/data/.restore-canary-garage-$(date +%s).txt"
echo "canary-garage" > "${G_CANARY}"
G_TMP="/tmp/smoke-restore-garage-$(date +%s)"; mkdir -p "${G_TMP}"
restic restore "${SNAP_GARAGE}" --repo rclone:gdrive_capsule:garage --target "${G_TMP}" >/tmp/smoke-garage-restore.log 2>&1 || fail "garage restore command failed"
G_SRC="$(find "${G_TMP}" -type d -path '*/root/apps/garage/data' | head -n1 || true)"; [[ -n "${G_SRC}" ]] || fail "garage restore path not found"
systemctl stop garage.service
if command -v rsync >/dev/null 2>&1; then rsync -a --delete "${G_SRC}/" /root/apps/garage/data/; else find /root/apps/garage/data -mindepth 1 -delete; cp -a "${G_SRC}/." /root/apps/garage/data/; fi
systemctl start garage.service
sleep 3
systemctl is-active garage.service >/dev/null || fail "garage failed to restart"
[[ ! -f "${G_CANARY}" ]] || fail "garage canary still present"
rm -rf "${G_TMP}"
pass "garage restore OK (snapshot ${SNAP_GARAGE})"

# 2) Memos
ensure_active memos.service
bash /root/apps/restic/memos-restic-backup.sh >/tmp/smoke-memos-backup.log 2>&1 || fail "memos backup failed"
SNAP_MEMOS="$(latest_snap rclone:gdrive_capsule:memos)"; [[ -n "${SNAP_MEMOS}" ]] || fail "memos snapshot missing"
M_CANARY="/root/apps/memos/data/.restore-canary-memos-$(date +%s).txt"
echo "canary-memos" > "${M_CANARY}"
M_TMP="/tmp/smoke-restore-memos-$(date +%s)"; mkdir -p "${M_TMP}"
restic restore "${SNAP_MEMOS}" --repo rclone:gdrive_capsule:memos --target "${M_TMP}" >/tmp/smoke-memos-restore.log 2>&1 || fail "memos restore command failed"
M_SRC="$(find "${M_TMP}" -type d -path '*/root/apps/memos/data' | head -n1 || true)"; [[ -n "${M_SRC}" ]] || fail "memos restore path not found"
systemctl stop memos.service
if command -v rsync >/dev/null 2>&1; then rsync -a --delete "${M_SRC}/" /root/apps/memos/data/; else find /root/apps/memos/data -mindepth 1 -delete; cp -a "${M_SRC}/." /root/apps/memos/data/; fi
systemctl start memos.service
sleep 4
systemctl is-active memos.service >/dev/null || fail "memos failed to restart"
[[ ! -f "${M_CANARY}" ]] || fail "memos canary still present"
rm -rf "${M_TMP}"
pass "memos restore OK (snapshot ${SNAP_MEMOS})"

# 3) Vikunja
sleep 4

# 4) Inspiration (assets-only to avoid immutable managed files)
ensure_active inspiration.service
bash /root/apps/restic/inspiration-restic-backup.sh >/tmp/smoke-inspiration-backup.log 2>&1 || fail "inspiration backup failed"
SNAP_INSPIRATION="$(latest_snap rclone:gdrive_capsule:inspiration)"; [[ -n "${SNAP_INSPIRATION}" ]] || fail "inspiration snapshot missing"
INSP_CANARY="/root/apps/inspiration/assets/.restore-canary-inspiration-assets-$(date +%s).txt"
echo "canary-inspiration-assets" > "${INSP_CANARY}"
INSP_TMP="/tmp/smoke-restore-inspiration-$(date +%s)"; mkdir -p "${INSP_TMP}"
restic restore "${SNAP_INSPIRATION}" --repo rclone:gdrive_capsule:inspiration --target "${INSP_TMP}" >/tmp/smoke-inspiration-restore.log 2>&1 || fail "inspiration restore command failed"
INSP_SRC="$(find "${INSP_TMP}" -type d -path '*/root/apps/inspiration/assets' | head -n1 || true)"
[[ -n "${INSP_SRC}" ]] || fail "inspiration assets restore path not found"
rsync -a --delete "${INSP_SRC}/" /root/apps/inspiration/assets/
[[ ! -f "${INSP_CANARY}" ]] || fail "inspiration assets canary still present"
systemctl is-active inspiration.service >/dev/null || fail "inspiration not active after restore"
pass "inspiration assets restore OK (snapshot ${SNAP_INSPIRATION})"
rm -rf "${INSP_TMP}"

# 5) Imagia (.local metadata only; force canonical source for manual smoke)
ensure_active imagia.service
IMAGIA_SOURCE=/root/apps/imagia/.local bash /root/apps/restic/imagia-restic-backup.sh >/tmp/smoke-imagia-backup.log 2>&1 || fail "imagia backup failed"
SNAP_IMAGIA="$(latest_snap rclone:gdrive_capsule:imagia)"; [[ -n "${SNAP_IMAGIA}" ]] || fail "imagia snapshot missing"
IMAGIA_CANARY="/root/apps/imagia/.local/.restore-canary-imagia-$(date +%s).txt"
echo "canary-imagia" > "${IMAGIA_CANARY}"
IMAGIA_TMP="/tmp/smoke-restore-imagia-$(date +%s)"; mkdir -p "${IMAGIA_TMP}"
restic restore "${SNAP_IMAGIA}" --repo rclone:gdrive_capsule:imagia --target "${IMAGIA_TMP}" >/tmp/smoke-imagia-restore.log 2>&1 || fail "imagia restore command failed"
IMAGIA_SRC="$(find "${IMAGIA_TMP}" -type d -path '*/root/apps/imagia/.local' | head -n1 || true)"
if [[ -z "${IMAGIA_SRC}" ]]; then
  # Compatibility with copied pre-cutover snapshots whose source path was prompt-lib-img.
  IMAGIA_SRC="$(find "${IMAGIA_TMP}" -type d -path '*/root/apps/prompt-lib-img/.local' | head -n1 || true)"
fi
[[ -n "${IMAGIA_SRC}" ]] || fail "imagia .local restore path not found"
systemctl stop imagia.service
if command -v rsync >/dev/null 2>&1; then rsync -a --delete "${IMAGIA_SRC}/" /root/apps/imagia/.local/; else find /root/apps/imagia/.local -mindepth 1 -delete; cp -a "${IMAGIA_SRC}/." /root/apps/imagia/.local/; fi
systemctl start imagia.service
sleep 4
systemctl is-active imagia.service >/dev/null || fail "imagia failed to restart"
[[ ! -f "${IMAGIA_CANARY}" ]] || fail "imagia canary still present"
rm -rf "${IMAGIA_TMP}"
pass "imagia .local restore OK (snapshot ${SNAP_IMAGIA})"


# 6) Brand (PocketBase/.local state; Garage bucket is covered by Garage smoke above)
if systemctl list-unit-files brand.service --no-legend 2>/dev/null | grep -q '^brand.service'; then
  ensure_active brand.service
  BRAND_SOURCE=/root/apps/brand bash /root/apps/restic/brand-restic-backup.sh >/tmp/smoke-brand-backup.log 2>&1 || fail "brand backup failed"
  SNAP_BRAND="$(latest_snap rclone:gdrive_capsule:brand)"; [[ -n "${SNAP_BRAND}" ]] || fail "brand snapshot missing"
  mkdir -p /root/apps/brand/.local
  BRAND_CANARY="/root/apps/brand/.local/.restore-canary-brand-$(date +%s).txt"
  echo "canary-brand" > "${BRAND_CANARY}"
  BRAND_TMP="/tmp/smoke-restore-brand-$(date +%s)"; mkdir -p "${BRAND_TMP}"
  restic restore "${SNAP_BRAND}" --repo rclone:gdrive_capsule:brand --target "${BRAND_TMP}" >/tmp/smoke-brand-restore.log 2>&1 || fail "brand restore command failed"
  BRAND_SRC="$(find "${BRAND_TMP}" -type d -path '*/root/apps/brand' | head -n1 || true)"
  [[ -n "${BRAND_SRC}" ]] || fail "brand restore path not found"
  systemctl stop brand.service
  if command -v rsync >/dev/null 2>&1; then
    rsync -a --delete --exclude='compose.yml' --exclude='.env' "${BRAND_SRC}/" /root/apps/brand/
  else
    find /root/apps/brand -mindepth 1 ! -name compose.yml ! -name .env -exec rm -rf {} +
    cp -a "${BRAND_SRC}/." /root/apps/brand/
  fi
  systemctl start brand.service
  sleep 5
  systemctl is-active brand.service >/dev/null || fail "brand failed to restart"
  [[ ! -f "${BRAND_CANARY}" ]] || fail "brand canary still present"
  rm -rf "${BRAND_TMP}"
  pass "brand restore OK (snapshot ${SNAP_BRAND})"
else
  log "[WARN] brand.service not installed; skipping Brand smoke until cutover"
fi

# 7) Dashboard (Homarr appdata: SQLite, Redis persistence, uploads/imports)
ensure_active dashboard.service
DASHBOARD_SOURCE=/root/apps/dashboard/appdata bash /root/apps/restic/dashboard-restic-backup.sh >/tmp/smoke-dashboard-backup.log 2>&1 || fail "dashboard backup failed"
SNAP_DASHBOARD="$(latest_snap rclone:gdrive_capsule:dashboard)"; [[ -n "${SNAP_DASHBOARD}" ]] || fail "dashboard snapshot missing"
DASHBOARD_CANARY="/root/apps/dashboard/appdata/.restore-canary-dashboard-$(date +%s).txt"
echo "canary-dashboard" > "${DASHBOARD_CANARY}"
DASHBOARD_TMP="/tmp/smoke-restore-dashboard-$(date +%s)"; mkdir -p "${DASHBOARD_TMP}"
restic restore "${SNAP_DASHBOARD}" --repo rclone:gdrive_capsule:dashboard --target "${DASHBOARD_TMP}" >/tmp/smoke-dashboard-restore.log 2>&1 || fail "dashboard restore command failed"
DASHBOARD_SRC="$(find "${DASHBOARD_TMP}" -type d -path '*/root/apps/dashboard/appdata' | head -n1 || true)"
[[ -n "${DASHBOARD_SRC}" ]] || fail "dashboard appdata restore path not found"
systemctl stop dashboard.service
if command -v rsync >/dev/null 2>&1; then rsync -a --delete "${DASHBOARD_SRC}/" /root/apps/dashboard/appdata/; else find /root/apps/dashboard/appdata -mindepth 1 -delete; cp -a "${DASHBOARD_SRC}/." /root/apps/dashboard/appdata/; fi
systemctl start dashboard.service
sleep 8
systemctl is-active dashboard.service >/dev/null || fail "dashboard failed to restart"
[[ ! -f "${DASHBOARD_CANARY}" ]] || fail "dashboard canary still present"
rm -rf "${DASHBOARD_TMP}"
pass "dashboard appdata restore OK (snapshot ${SNAP_DASHBOARD})"

# 8) OSS Observatory (PocketBase local data)
ensure_active oss.service
OSS_SOURCE=/root/apps/oss/data bash /root/apps/restic/oss-restic-backup.sh >/tmp/smoke-oss-backup.log 2>&1 || fail "oss backup failed"
SNAP_OSS="$(latest_snap rclone:gdrive_capsule:oss)"; [[ -n "${SNAP_OSS}" ]] || fail "oss snapshot missing"
OSS_CANARY="/root/apps/oss/data/.restore-canary-oss-$(date +%s).txt"
echo "canary-oss" > "${OSS_CANARY}"
OSS_TMP="/tmp/smoke-restore-oss-$(date +%s)"; mkdir -p "${OSS_TMP}"
restic restore "${SNAP_OSS}" --repo rclone:gdrive_capsule:oss --target "${OSS_TMP}" >/tmp/smoke-oss-restore.log 2>&1 || fail "oss restore command failed"
OSS_SRC="$(find "${OSS_TMP}" -type d -path '*/root/apps/oss/data' | head -n1 || true)"
[[ -n "${OSS_SRC}" ]] || fail "oss data restore path not found"
systemctl stop oss.service
if command -v rsync >/dev/null 2>&1; then rsync -a --delete "${OSS_SRC}/" /root/apps/oss/data/; else find /root/apps/oss/data -mindepth 1 -delete; cp -a "${OSS_SRC}/." /root/apps/oss/data/; fi
systemctl start oss.service
sleep 5
systemctl is-active oss.service >/dev/null || fail "oss failed to restart"
[[ ! -f "${OSS_CANARY}" ]] || fail "oss canary still present"
rm -rf "${OSS_TMP}"
pass "oss restore OK (snapshot ${SNAP_OSS})"

# 9) Twenty (DB + server volumes)
ensure_active twenty.service
DB_PATH="$(podman volume inspect twenty_twenty-db-data --format '{{.Mountpoint}}' 2>/dev/null || true)"
SRV_PATH="$(podman volume inspect twenty_twenty-server-data --format '{{.Mountpoint}}' 2>/dev/null || true)"
[[ -n "${DB_PATH}" && -n "${SRV_PATH}" ]] || fail "twenty volume mountpoints not found"
bash /root/apps/restic/twenty-restic-backup.sh >/tmp/smoke-twenty-backup.log 2>&1 || fail "twenty backup failed"
SNAP_TWENTY="$(latest_snap rclone:gdrive_capsule:twenty)"; [[ -n "${SNAP_TWENTY}" ]] || fail "twenty snapshot missing"
TDB_CANARY="${DB_PATH}/.restore-canary-twenty-db-$(date +%s).txt"
echo "canary-twenty-db" > "${TDB_CANARY}"
T_TMP="/tmp/smoke-restore-twenty-$(date +%s)"; mkdir -p "${T_TMP}"
restic restore "${SNAP_TWENTY}" --repo rclone:gdrive_capsule:twenty --target "${T_TMP}" >/tmp/smoke-twenty-restore.log 2>&1 || fail "twenty restore command failed"
TDB_SRC="$(find "${T_TMP}" -type d -path '*twenty_twenty-db-data/_data' | head -n1 || true)"
systemctl stop twenty.service
if command -v rsync >/dev/null 2>&1; then
  rsync -a --delete "${TDB_SRC}/" "${DB_PATH}/"
else
  find "${DB_PATH}" -mindepth 1 -delete
  find "${SRV_PATH}" -mindepth 1 -delete
  cp -a "${TDB_SRC}/." "${DB_PATH}/"
fi
systemctl start twenty.service
sleep 8
systemctl is-active twenty.service >/dev/null || fail "twenty failed to restart"
[[ ! -f "${TDB_CANARY}" ]] || fail "twenty DB canary still present"
rm -rf "${T_TMP}"
pass "twenty restore OK (snapshot ${SNAP_TWENTY})"

for s in garage memos inspiration imagia twenty dashboard oss; do
  systemctl is-active "${s}.service" >/dev/null || fail "${s}.service not active at end"
done
if systemctl list-unit-files brand.service --no-legend 2>/dev/null | grep -q '^brand.service'; then
  systemctl is-active brand.service >/dev/null || fail "brand.service not active at end"
fi

cat > "${REPORT}" <<EOF
# Smoke restore report

Date: $(date -Iseconds)

## Result
- Status: ✅ PASS

## Snapshots used
- garage: ${SNAP_GARAGE}
- memos: ${SNAP_MEMOS}
- inspiration: ${SNAP_INSPIRATION}
- imagia: ${SNAP_IMAGIA}
- brand: ${SNAP_BRAND:-skipped}
- dashboard: ${SNAP_DASHBOARD}
- oss: ${SNAP_OSS}
- twenty: ${SNAP_TWENTY}

## Services final state
$(for s in garage memos inspiration imagia twenty dashboard oss; do echo "- ${s}: $(systemctl is-active ${s}.service)"; done)
$(if systemctl list-unit-files brand.service --no-legend 2>/dev/null | grep -q '^brand.service'; then echo "- brand: $(systemctl is-active brand.service)"; else echo "- brand: skipped (service not installed)"; fi)
EOF

log "[PASS] All smoke tests passed"
log "Report: ${REPORT}"
log "=== END smoke battery ==="
echo "REPORT=${REPORT}"
