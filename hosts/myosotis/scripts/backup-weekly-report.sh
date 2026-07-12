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

# Source de vérité locale du rapport. Les alertes Grafana utilisent les métriques
# VictoriaMetrics ; les CT Daisy ne les exposent pas encore tous, donc le rapport
# les vérifie aussi par SSH best-effort pour éviter de les rendre invisibles.
NODE_BACKUP_HOSTS_REGEX="dandelion|whitelily"
NODE_BACKUP_TIMERS_REGEX="gitea-backup.timer|n8n-backup.timer|backup-n8n-data.timer"
NODE_BACKUP_SERVICES_REGEX="gitea-backup.service|n8n-backup.service|backup-n8n-data.service"

# Format: app|host|timer|service|repo
DAISY_BACKUPS=$(cat <<'EOF'
garage|lotus|garage-restic-backup.timer|garage-restic-backup.service|rclone:gdrive_capsule:garage
memos|violet|memos-restic-backup.timer|memos-restic-backup.service|rclone:gdrive_capsule:memos
inspiration|zinnia|inspiration-restic-backup.timer|inspiration-restic-backup.service|rclone:gdrive_capsule:inspiration
imagia|dahlia|imagia-restic-backup.timer|imagia-restic-backup.service|rclone:gdrive_capsule:imagia
brand|peony|brand-restic-backup.timer|brand-restic-backup.service|rclone:gdrive_capsule:brand
dashboard|freesia|dashboard-restic-backup.timer|dashboard-restic-backup.service|rclone:gdrive_capsule:dashboard
twenty|gardenia|twenty-restic-backup.timer|twenty-restic-backup.service|rclone:gdrive_capsule:twenty
oss|cosmos|oss-restic-backup.timer|oss-restic-backup.service|rclone:gdrive_capsule:oss
content|azalea|content-restic-backup.timer|content-restic-backup.service|rclone:gdrive_capsule:content
documents|lily|documents-restic-backup.timer|documents-restic-backup.service|rclone:gdrive_capsule:documents
EOF
)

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
    1|1.*|active) printf '✅' ;;
    0|0.*|failed|inactive) printf '❌' ;;
    *) printf '❔' ;;
  esac
}

ssh_systemd_timer_status() {
  local host="$1"
  local timer="$2"
  timeout 12 ssh \
    -o BatchMode=yes \
    -o ConnectTimeout=5 \
    -o StrictHostKeyChecking=accept-new \
    "root@${host}" \
    "active=0; systemctl is-active --quiet '${timer}' && active=1; last=\$(systemctl show -p LastTriggerUSec --value '${timer}' 2>/dev/null || true); printf '%s\t%s\n' \"\$active\" \"\${last:-n/a}\"" \
    2>/dev/null || true
}

ssh_systemd_service_failed() {
  local host="$1"
  local service="$2"
  timeout 12 ssh \
    -o BatchMode=yes \
    -o ConnectTimeout=5 \
    -o StrictHostKeyChecking=accept-new \
    "root@${host}" \
    "systemctl is-failed --quiet '${service}' && echo 1 || echo 0" \
    2>/dev/null || true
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

# Résumé des alertes backup Grafana actuellement actives. Grafana peut renvoyer
# des états libellés "Normal (NoData)" : ils ne sont plus comptés comme alertes
# actives, et seuls les NoData non-Normal restent listés comme actionables.
backup_alerts_json="[]"
if [[ -r "${GRAFANA_PASSWORD_FILE}" ]]; then
  grafana_password="$(<"${GRAFANA_PASSWORD_FILE}")"
  backup_alerts_json="$(curl -fsS -u "admin:${grafana_password}" \
    "${GRAFANA_URL}/api/prometheus/grafana/api/v1/alerts" \
    | jq '[.data.alerts[]? | select(.labels.area == "backup") | {alertname:.labels.alertname, state, host:.labels.host, name:.labels.name, repo:.labels.repo}]')"
fi
backup_firing_count="$(jq '[.[] | select((.state | startswith("Normal")) | not)] | length' <<<"${backup_alerts_json}")"
backup_nodata_count="$(jq '[.[] | select((.state | contains("NoData")) and ((.state | startswith("Normal")) | not))] | length' <<<"${backup_alerts_json}")"

{
  echo "Résumé"
  echo "- Alertes backup firing/actionables : ${backup_firing_count}"
  echo "- Alertes backup en NoData non comptées comme actives : ${backup_nodata_count}"
  echo
} >> "${REPORT_FILE}"

if (( backup_firing_count > 0 )); then
  {
    echo "Alertes backup actives"
    jq -r '.[] | select((.state | startswith("Normal")) | not) | "- [\(.state)] \(.alertname) — host=\(.host // "n/a") unit=\(.name // "n/a") repo=\(.repo // "n/a")"' <<<"${backup_alerts_json}"
    echo
  } >> "${REPORT_FILE}"
fi

if (( backup_nodata_count > 0 )); then
  {
    echo "Alertes backup NoData à examiner"
    jq -r '.[] | select((.state | contains("NoData")) and ((.state | startswith("Normal")) | not)) | "- [\(.state)] \(.alertname) — host=\(.host // "n/a") unit=\(.name // "n/a") repo=\(.repo // "n/a")"' <<<"${backup_alerts_json}"
    echo
  } >> "${REPORT_FILE}"
fi

# Services backup historiques exposés par Node Exporter.
failed_query="node_systemd_unit_state{host=~\"${NODE_BACKUP_HOSTS_REGEX}\",name=~\"${NODE_BACKUP_SERVICES_REGEX}\",state=\"failed\"}"
failed_json="$(query_vm "${failed_query}")"
failed_count="$(jq '[.data.result[]? | select(.value[1] | tonumber > 0.5)] | length' <<<"${failed_json}")"

{
  echo "Services backup historiques en failed"
  if [[ "${failed_count}" == "0" ]]; then
    echo "- ✅ Aucun service backup historique en failed"
  else
    jq -r '.data.result[]? | select(.value[1] | tonumber > 0.5) | "- ❌ \(.metric.host) / \(.metric.name)"' <<<"${failed_json}"
  fi
  echo
} >> "${REPORT_FILE}"

# Timers historiques exposés par Node Exporter.
timer_active_query="node_systemd_unit_state{host=~\"${NODE_BACKUP_HOSTS_REGEX}\",name=~\"${NODE_BACKUP_TIMERS_REGEX}\",state=\"active\"}"
timer_active_json="$(query_vm "${timer_active_query}")"

{
  echo "Timers backup historiques"
  jq -r '.data.result[]? | [.metric.host, .metric.name, .value[1]] | @tsv' <<<"${timer_active_json}" \
    | sort \
    | while IFS=$'\t' read -r host name value; do
        printf -- '- %s %s / %s active=%s\n' "$(ok_icon "${value}")" "${host}" "${name}" "${value}"
      done
  echo
} >> "${REPORT_FILE}"

# Dernier déclenchement des timers historiques.
timer_last_query="time() - node_systemd_timer_last_trigger_seconds{host=~\"${NODE_BACKUP_HOSTS_REGEX}\",name=~\"${NODE_BACKUP_TIMERS_REGEX}\"}"
timer_last_json="$(query_vm "${timer_last_query}")"

{
  echo "Dernier déclenchement connu — backups historiques"
  jq -r '.data.result[]? | [.metric.host, .metric.name, .value[1]] | @tsv' <<<"${timer_last_json}" \
    | sort \
    | while IFS=$'\t' read -r host name age; do
        printf -- '- %s / %s : il y a %s\n' "${host}" "${name}" "$(human_age "${age}")"
      done
  echo
} >> "${REPORT_FILE}"

# Backups Daisy/CT : vérification directe SSH best-effort pour couvrir les CTs
# qui ne sont pas encore dans VictoriaMetrics.
{
  echo "Backups applicatifs Daisy / CT"
  while IFS='|' read -r app host timer service repo; do
    [[ -n "${app}" ]] || continue
    status_line="$(ssh_systemd_timer_status "${host}" "${timer}")"
    service_failed="$(ssh_systemd_service_failed "${host}" "${service}")"
    if [[ -z "${status_line}" ]]; then
      printf -- '- ⚠️ %s / %s : vérification SSH indisponible — timer=%s repo=%s\n' "${app}" "${host}" "${timer}" "${repo}"
      continue
    fi
    IFS=$'\t' read -r active last_trigger <<<"${status_line}"
    failed_suffix=""
    if [[ "${service_failed}" == "1" ]]; then
      failed_suffix=" service=${service} failed=1"
    fi
    printf -- '- %s %s / %s : timer=%s active=%s last_trigger=%s repo=%s%s\n' \
      "$(ok_icon "${active}")" "${app}" "${host}" "${timer}" "${active}" "${last_trigger:-n/a}" "${repo}" "${failed_suffix}"
  done <<<"${DAISY_BACKUPS}"
  echo
} >> "${REPORT_FILE}"

# Poppy a été retiré des cibles monitorées pendant le remplacement PBS. Ne pas
# afficher de sections Restic vides/noisy tant qu'il n'est pas re-déclaré.
poppy_up_json="$(query_vm 'up{job="node",host="poppy"}')"
poppy_up_count="$(jq '.data.result | length' <<<"${poppy_up_json}")"
if (( poppy_up_count > 0 )); then
  restic_count_json="$(query_vm 'restic_snapshots_count{host="poppy",repo=~"garage|twenty|imagia|brand|oss|memos|inspiration"}')"
  restic_success_json="$(query_vm 'restic_snapshots_scrape_success{host="poppy",repo=~"garage|twenty|imagia|brand|oss|memos|inspiration"}')"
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
else
  {
    echo "Snapshots Restic Poppy"
    echo "- ℹ️ Poppy est hors monitoring Node Exporter ; les anciens checks Restic Poppy sont suspendus dans ce rapport. Voir issue #486 pour la réactivation."
    echo
  } >> "${REPORT_FILE}"
fi

# Disponibilité des hosts backup historiques.
up_json="$(query_vm "up{job=\"node\",host=~\"${NODE_BACKUP_HOSTS_REGEX}\"}")"
{
  echo "Disponibilité monitoring — hosts backup historiques"
  jq -r '.data.result[]? | [.metric.host, .value[1]] | @tsv' <<<"${up_json}" \
    | sort \
    | while IFS=$'\t' read -r host value; do
        printf -- '- %s %s node_exporter=%s\n' "$(ok_icon "${value}")" "${host}" "${value}"
      done
  echo
} >> "${REPORT_FILE}"

# Disque root pour les hosts backup historiques.
disk_json="$(query_vm "100 - (node_filesystem_avail_bytes{job=\"node\",host=~\"${NODE_BACKUP_HOSTS_REGEX}\",mountpoint=\"/\",fstype!~\"tmpfs|overlay\"} / node_filesystem_size_bytes{job=\"node\",host=~\"${NODE_BACKUP_HOSTS_REGEX}\",mountpoint=\"/\",fstype!~\"tmpfs|overlay\"}) * 100")"
{
  echo "Disque root — hosts backup historiques"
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
