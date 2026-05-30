#!/usr/bin/env bash
# Expose le nombre de snapshots Restic par repo via le textfile collector Node Exporter.
set -euo pipefail

export XDG_CACHE_HOME="${XDG_CACHE_HOME:-/root/.cache}"
export RESTIC_PASSWORD
RESTIC_PASSWORD="$(grep '^RESTIC_PASSWORD=' /root/.config/restic/env | tr -d "'" | cut -d= -f2-)"

TEXTFILE_DIR="${TEXTFILE_DIR:-/var/lib/prometheus/node-exporter}"
METRICS_FILE="${TEXTFILE_DIR}/restic_snapshots.prom"
TMP_FILE="${METRICS_FILE}.$$"
LOG="/var/log/restic-snapshots-metrics.log"
REPOS=(garage twenty prompt-lib-img imagia memos vikunja moodboard inspiration)

mkdir -p "${TEXTFILE_DIR}" "$(dirname "${LOG}")"

{
  echo "# HELP restic_snapshots_count Nombre de snapshots Restic visibles par repo."
  echo "# TYPE restic_snapshots_count gauge"
  echo "# HELP restic_snapshots_scrape_success Etat du dernier comptage Restic par repo, 1 succes, 0 echec."
  echo "# TYPE restic_snapshots_scrape_success gauge"
  echo "# HELP restic_snapshots_metrics_last_run_seconds Timestamp Unix du dernier run du collecteur Restic snapshots."
  echo "# TYPE restic_snapshots_metrics_last_run_seconds gauge"

  for repo in "${REPOS[@]}"; do
    restic_repo="rclone:gdrive_capsule:${repo}"
    err_file="$(mktemp)"
    if json="$(timeout 180 restic snapshots --repo "${restic_repo}" --json 2>"${err_file}")"; then
      count="$(python3 -c 'import json,sys; print(len(json.load(sys.stdin)))' <<<"${json}")"
      printf 'restic_snapshots_count{repo="%s"} %s\n' "${repo}" "${count}"
      printf 'restic_snapshots_scrape_success{repo="%s"} 1\n' "${repo}"
    else
      printf 'restic_snapshots_scrape_success{repo="%s"} 0\n' "${repo}"
      printf '[%s] repo=%s failed: %s\n' "$(date --iso-8601=seconds)" "${repo}" "$(tr '\n' ' ' < "${err_file}")" >> "${LOG}"
    fi
    rm -f "${err_file}"
  done

  printf 'restic_snapshots_metrics_last_run_seconds %s\n' "$(date +%s)"
} > "${TMP_FILE}"

chmod 0644 "${TMP_FILE}"
mv "${TMP_FILE}" "${METRICS_FILE}"
