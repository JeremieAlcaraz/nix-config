#!/usr/bin/env bash
set -euo pipefail

MODE="${1:---send}"
VM_URL="${VM_URL:-http://127.0.0.1:8428}"
GRAFANA_URL="${GRAFANA_URL:-http://127.0.0.1:3000}"

GMAIL_FROM_FILE="${GMAIL_FROM_FILE:-/run/secrets/gmail/from}"
GMAIL_TO_FILE="${GMAIL_TO_FILE:-/run/secrets/gmail/to}"
GMAIL_PASSWORD_FILE="${GMAIL_PASSWORD_FILE:-/run/secrets/gmail/app_password}"
TELEGRAM_TOKEN_FILE="${TELEGRAM_TOKEN_FILE:-/run/secrets/telegram/bot_token}"
TELEGRAM_CHAT_ID_FILE="${TELEGRAM_CHAT_ID_FILE:-/run/secrets/telegram/chat_id}"
GRAFANA_PASSWORD_FILE="${GRAFANA_PASSWORD_FILE:-/run/secrets/grafana_admin_password}"

usage() {
  cat <<'EOF'
Usage: backup-weekly-report [--send|--stdout]

  --stdout  Génère le rapport sur stdout, sans envoyer.
  --send    Génère puis envoie par email et Telegram (défaut).
EOF
}

case "${MODE}" in
  --send|--stdout) ;;
  --help|-h) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

query_vm() {
  local query="$1"
  curl -fsS -G "${VM_URL}/api/v1/query" --data-urlencode "query=${query}"
}

human_age() {
  local seconds="${1%.*}"
  if [[ -z "${seconds}" || ! "${seconds}" =~ ^[0-9]+$ ]]; then
    echo "n/a"
    return
  fi
  local days=$((seconds / 86400))
  local hours=$(((seconds % 86400) / 3600))
  local minutes=$(((seconds % 3600) / 60))
  if (( days > 0 )); then
    printf '%dj %02dh' "${days}" "${hours}"
  elif (( hours > 0 )); then
    printf '%dh %02dm' "${hours}" "${minutes}"
  else
    printf '%dm' "${minutes}"
  fi
}

ok_icon() {
  case "$1" in
    1|1.*) printf '✅' ;;
    0|0.*) printf '❌' ;;
    *) printf '❔' ;;
  esac
}

REPORT_FILE="$(mktemp)"
EMAIL_FILE="$(mktemp)"
trap 'rm -f "${REPORT_FILE}" "${EMAIL_FILE}"' EXIT

now_iso="$(date '+%Y-%m-%d %H:%M:%S %Z')"
week="$(date '+%G-W%V')"

{
  echo "Rapport backup infra — ${week}"
  echo "Généré le ${now_iso} par myosotis"
  echo
} > "${REPORT_FILE}"

# Résumé des alertes backup Grafana actuellement actives.
backup_alerts_json="[]"
if [[ -r "${GRAFANA_PASSWORD_FILE}" ]]; then
  grafana_password="$(<"${GRAFANA_PASSWORD_FILE}")"
  backup_alerts_json="$(curl -fsS -u "admin:${grafana_password}" \
    "${GRAFANA_URL}/api/prometheus/grafana/api/v1/alerts" \
    | jq '[.data.alerts[]? | select(.labels.area == "backup" and .state != "Normal") | {alertname:.labels.alertname, state, host:.labels.host, name:.labels.name}]')"
fi
backup_alerts_count="$(jq 'length' <<<"${backup_alerts_json}")"

{
  echo "Résumé"
  echo "- Alertes backup actives : ${backup_alerts_count}"
  echo
} >> "${REPORT_FILE}"

if (( backup_alerts_count > 0 )); then
  {
    echo "Alertes backup actives"
    jq -r '.[] | "- [\(.state)] \(.alertname) — host=\(.host // "n/a") unit=\(.name // "n/a")"' <<<"${backup_alerts_json}"
    echo
  } >> "${REPORT_FILE}"
fi

# Services backup/prune failed.
failed_query='node_systemd_unit_state{host=~"poppy|dandelion|whitelily",name=~"gitea-backup.service|n8n-backup.service|backup-n8n-data.service|garage-restic-backup.service|twenty-restic-backup.service|prompt-lib-img-restic-backup.service|memos-restic-backup.service|vikunja-restic-backup.service|moodboard-restic-backup.service|restic-prune.service|restic-snapshots-metrics.service",state="failed"}'
failed_json="$(query_vm "${failed_query}")"
failed_count="$(jq '[.data.result[]? | select(.value[1] | tonumber > 0.5)] | length' <<<"${failed_json}")"

{
  echo "Services backup/prune failed"
  if [[ "${failed_count}" == "0" ]]; then
    echo "- ✅ Aucun service backup/prune en failed"
  else
    jq -r '.data.result[]? | select(.value[1] | tonumber > 0.5) | "- ❌ \(.metric.host) / \(.metric.name)"' <<<"${failed_json}"
  fi
  echo
} >> "${REPORT_FILE}"

# Timers actifs.
timer_active_query='node_systemd_unit_state{host=~"poppy|dandelion|whitelily",name=~"gitea-backup.timer|n8n-backup.timer|backup-n8n-data.timer|garage-restic-backup.timer|twenty-restic-backup.timer|prompt-lib-img-restic-backup.timer|memos-restic-backup.timer|vikunja-restic-backup.timer|moodboard-restic-backup.timer|restic-prune.timer|restic-snapshots-metrics.timer",state="active"}'
timer_active_json="$(query_vm "${timer_active_query}")"

{
  echo "Timers backup/prune"
  jq -r '.data.result[]? | [.metric.host, .metric.name, .value[1]] | @tsv' <<<"${timer_active_json}" \
    | sort \
    | while IFS=$'\t' read -r host name value; do
        printf -- '- %s %s / %s active=%s\n' "$(ok_icon "${value}")" "${host}" "${name}" "${value}"
      done
  echo
} >> "${REPORT_FILE}"

# Dernier déclenchement des timers.
timer_last_query='time() - node_systemd_timer_last_trigger_seconds{host=~"poppy|dandelion|whitelily",name=~"gitea-backup.timer|n8n-backup.timer|backup-n8n-data.timer|garage-restic-backup.timer|twenty-restic-backup.timer|prompt-lib-img-restic-backup.timer|memos-restic-backup.timer|vikunja-restic-backup.timer|moodboard-restic-backup.timer|restic-prune.timer|restic-snapshots-metrics.timer"}'
timer_last_json="$(query_vm "${timer_last_query}")"

{
  echo "Dernier déclenchement connu"
  jq -r '.data.result[]? | [.metric.host, .metric.name, .value[1]] | @tsv' <<<"${timer_last_json}" \
    | sort \
    | while IFS=$'\t' read -r host name age; do
        printf -- '- %s / %s : il y a %s\n' "${host}" "${name}" "$(human_age "${age}")"
      done
  echo
} >> "${REPORT_FILE}"

# Santé des repos Restic Poppy, y compris les repos de migration inspiration et imagia.
restic_count_json="$(query_vm 'restic_snapshots_count{host="poppy",repo=~"garage|twenty|prompt-lib-img|imagia|memos|vikunja|moodboard|inspiration"}')"
restic_success_json="$(query_vm 'restic_snapshots_scrape_success{host="poppy",repo=~"garage|twenty|prompt-lib-img|imagia|memos|vikunja|moodboard|inspiration"}')"
{
  echo "Snapshots Restic Poppy"
  jq -r '.data.result[]? | [.metric.repo, .value[1]] | @tsv' <<<"${restic_count_json}" \
    | sort \
    | while IFS=$'\t' read -r repo count; do
        printf -- '- %s : %s snapshots\n' "${repo}" "${count}"
      done
  echo
  echo "Collecte snapshots Restic Poppy"
  jq -r '.data.result[]? | [.metric.repo, .value[1]] | @tsv' <<<"${restic_success_json}" \
    | sort \
    | while IFS=$'\t' read -r repo value; do
        printf -- '- %s %s scrape_success=%s\n' "$(ok_icon "${value}")" "${repo}" "${value}"
      done
  echo
} >> "${REPORT_FILE}"

# Disponibilité des hosts backup.
up_json="$(query_vm 'up{job="node",host=~"poppy|dandelion|whitelily"}')"
{
  echo "Disponibilité monitoring"
  jq -r '.data.result[]? | [.metric.host, .value[1]] | @tsv' <<<"${up_json}" \
    | sort \
    | while IFS=$'\t' read -r host value; do
        printf -- '- %s %s node_exporter=%s\n' "$(ok_icon "${value}")" "${host}" "${value}"
      done
  echo
} >> "${REPORT_FILE}"

# Disque root pour les hosts backup.
disk_json="$(query_vm '100 - (node_filesystem_avail_bytes{job="node",host=~"poppy|dandelion|whitelily",mountpoint="/",fstype!~"tmpfs|overlay"} / node_filesystem_size_bytes{job="node",host=~"poppy|dandelion|whitelily",mountpoint="/",fstype!~"tmpfs|overlay"}) * 100')"
{
  echo "Disque root"
  jq -r '.data.result[]? | [.metric.host, .value[1]] | @tsv' <<<"${disk_json}" \
    | sort \
    | while IFS=$'\t' read -r host value; do
        printf -- '- %s : %.1f%% utilisés\n' "${host}" "${value}"
      done
  echo
  echo "Runbook : docs/RUNBOOK-ALERTES.md"
} >> "${REPORT_FILE}"

if [[ "${MODE}" == "--stdout" ]]; then
  cat "${REPORT_FILE}"
  exit 0
fi

for secret in "${GMAIL_FROM_FILE}" "${GMAIL_TO_FILE}" "${GMAIL_PASSWORD_FILE}" "${TELEGRAM_TOKEN_FILE}" "${TELEGRAM_CHAT_ID_FILE}"; do
  [[ -r "${secret}" ]] || { echo "Secret illisible: ${secret}" >&2; exit 1; }
done

gmail_from="$(<"${GMAIL_FROM_FILE}")"
gmail_to="$(<"${GMAIL_TO_FILE}")"
gmail_password="$(<"${GMAIL_PASSWORD_FILE}")"
telegram_token="$(<"${TELEGRAM_TOKEN_FILE}")"
telegram_chat_id="$(<"${TELEGRAM_CHAT_ID_FILE}")"

{
  echo "Subject: Rapport backup infra — ${week}"
  echo "From: ${gmail_from}"
  echo "To: ${gmail_to}"
  echo "Content-Type: text/plain; charset=UTF-8"
  echo
  cat "${REPORT_FILE}"
} > "${EMAIL_FILE}"

curl -fsS --url "smtp://smtp.gmail.com:587" \
  --ssl-reqd \
  --mail-from "${gmail_from}" \
  --mail-rcpt "${gmail_to}" \
  --user "${gmail_from}:${gmail_password}" \
  --upload-file "${EMAIL_FILE}" >/dev/null

curl -fsS -X POST "https://api.telegram.org/bot${telegram_token}/sendMessage" \
  --data-urlencode "chat_id=${telegram_chat_id}" \
  --data-urlencode "text=$(cat "${REPORT_FILE}")" >/dev/null

echo "Rapport backup hebdomadaire envoyé par email et Telegram."
