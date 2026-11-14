#!/usr/bin/env bash
set -euo pipefail

MODE="${1:---send}"
VM_URL="${VM_URL:-http://127.0.0.1:8428}"
GRAFANA_URL="${GRAFANA_URL:-http://127.0.0.1:3000}"
GRAFANA_PUBLIC_URL="${GRAFANA_PUBLIC_URL:-https://host.tailnet.example}"

GMAIL_FROM_FILE="${GMAIL_FROM_FILE:-/run/secrets/gmail/from}"
GMAIL_TO_FILE="${GMAIL_TO_FILE:-/run/secrets/gmail/to}"
GMAIL_PASSWORD_FILE="${GMAIL_PASSWORD_FILE:-/run/secrets/gmail/app_password}"
TELEGRAM_TOKEN_FILE="${TELEGRAM_TOKEN_FILE:-/run/secrets/telegram/bot_token}"
TELEGRAM_CHAT_ID_FILE="${TELEGRAM_CHAT_ID_FILE:-/run/secrets/telegram/chat_id}"
GRAFANA_PASSWORD_FILE="${GRAFANA_PASSWORD_FILE:-/run/secrets/grafana_admin_password}"

# Backups NixOS natifs exposés directement par Node Exporter sur Dandelion et Mimosa.
# Les backups applicatifs des CT Daisy/Crocus utilisent leurs collecteurs textfile.
NODE_BACKUP_HOSTS_REGEX="dandelion|mimosa"
NODE_BACKUP_TIMERS_REGEX="(gitea-restic|j12zdotcom-surrealdb-restic)-(backup|prune|check)[.]timer"
NODE_BACKUP_SERVICES_REGEX="(gitea-restic|j12zdotcom-surrealdb-restic)-(backup|prune|check)[.]service"

usage() {
  cat <<'EOF'
Usage: backup-weekly-report [--send|--stdout]

  --stdout  Génère le rapport texte sur stdout, sans envoyer.
  --send    Génère puis envoie par email HTML+texte et Telegram texte (défaut).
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
  if [[ -z "${seconds}" || ! "${seconds}" =~ ^-?[0-9]+$ || "${seconds}" -lt 0 ]]; then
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

human_bytes() {
  local bytes="${1%.*}"
  if [[ -z "$bytes" || ! "$bytes" =~ ^[0-9]+$ ]]; then echo 'n/a'; return; fi
  awk -v bytes="$bytes" 'BEGIN {
    split("B KiB MiB GiB TiB", units, " "); value=bytes+0; unit=1;
    while (value >= 1024 && unit < 5) { value /= 1024; unit++ }
    if (unit == 1) printf "%d %s", value, units[unit]; else printf "%.1f %s", value, units[unit]
  }'
}

native_age_label() {
  local age="${1%.*}"
  # A newly installed systemd timer reports last_trigger=0 until its first
  # calendar activation. The age query then looks ~56 years old; represent
  # that bootstrap state as unavailable rather than stale.
  if [[ -z "${age}" || ! "${age}" =~ ^[0-9]+$ || "${age}" -gt 315360000 ]]; then
    echo "n/a"
    return
  fi
  human_age "${age}"
}

daisy_age_label() {
  local check="$1"
  local age="${2%.*}"
  if [[ "${check}" != "1" && "${check}" != "1.0" ]]; then
    echo "n/a"
    return
  fi
  if [[ -z "${age}" || ! "${age}" =~ ^[0-9]+$ || "${age}" -gt 315360000 ]]; then
    echo "n/a"
    return
  fi
  human_age "${age}"
}

is_one() {
  [[ "$1" == "1" || "$1" == "1.0" || "$1" == "1.00" ]]
}

status_icon() {
  case "$1" in
    ok) printf '✅' ;;
    warning) printf '⚠️' ;;
    critical) printf '❌' ;;
    info) printf '⏸️' ;;
    *) printf '•' ;;
  esac
}

html_escape() {
  local s="$1"
  s="${s//&/&amp;}"
  s="${s//</&lt;}"
  s="${s//>/&gt;}"
  s="${s//\"/&quot;}"
  printf '%s' "${s}"
}

friendly_app() {
  case "$1" in
    garage) printf 'Garage / S3' ;;
    memos) printf 'Memos' ;;
    inspiration) printf 'Inspiration' ;;
    imagia) printf 'Imagia' ;;
    brand) printf 'Brand' ;;
    dashboard) printf 'Dashboard' ;;
    twenty) printf 'Twenty CRM' ;;
    oss) printf 'OSS Observatory' ;;
    content) printf 'Content' ;;
    documents) printf 'Documents' ;;
    reminderd) printf 'Reminders' ;;
    cliproxyapi) printf 'CLIProxyAPI' ;;
    matrix-gmessages) printf 'Matrix Google Messages' ;;
    matrix-meta) printf 'Matrix Meta' ;;
    matrix-instagram) printf 'Matrix Instagram' ;;
    matrix-core) printf 'Matrix homeserver' ;;
    *) printf '%s' "$1" ;;
  esac
}

friendly_unit() {
  case "$1" in
    gitea-restic-backup.timer|gitea-restic-backup.service) printf 'Gitea — backup quotidien' ;;
    gitea-restic-prune.timer|gitea-restic-prune.service) printf 'Gitea — rétention' ;;
    gitea-restic-check.timer|gitea-restic-check.service) printf 'Gitea — contrôle dépôt' ;;
    j12zdotcom-surrealdb-restic-backup.timer|j12zdotcom-surrealdb-restic-backup.service) printf 'J12Z SurrealDB — backup quotidien' ;;
    j12zdotcom-surrealdb-restic-prune.timer|j12zdotcom-surrealdb-restic-prune.service) printf 'J12Z SurrealDB — rétention' ;;
    j12zdotcom-surrealdb-restic-check.timer|j12zdotcom-surrealdb-restic-check.service) printf 'J12Z SurrealDB — contrôle dépôt' ;;
    *) printf '%s' "$1" ;;
  esac
}

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT
TEXT_REPORT_FILE="${TMP_DIR}/report.txt"
HTML_REPORT_FILE="${TMP_DIR}/report.html"
EMAIL_FILE="${TMP_DIR}/email.eml"
HISTORICAL_ROWS="${TMP_DIR}/historical.tsv"
HISTORICAL_FAILED_ROWS="${TMP_DIR}/historical_failed.tsv"
DAISY_ROWS="${TMP_DIR}/daisy.tsv"
DAISY_PROBLEM_ROWS="${TMP_DIR}/daisy_problems.tsv"
CROCUS_ROWS="${TMP_DIR}/crocus.tsv"
CROCUS_PROBLEM_ROWS="${TMP_DIR}/crocus_problems.tsv"
ALERT_ROWS="${TMP_DIR}/alerts.tsv"
NODATA_ROWS="${TMP_DIR}/nodata.tsv"
DISK_ROWS="${TMP_DIR}/disk.tsv"
UP_ROWS="${TMP_DIR}/up.tsv"

now_iso="$(date '+%Y-%m-%d %H:%M:%S %Z')"
week="$(date '+%G-W%V')"

# Grafana alerts.
backup_alerts_json="[]"
if [[ -r "${GRAFANA_PASSWORD_FILE}" ]]; then
  grafana_password="$(<"${GRAFANA_PASSWORD_FILE}")"
  backup_alerts_json="$(curl -fsS -u "admin:${grafana_password}" \
    "${GRAFANA_URL}/api/prometheus/grafana/api/v1/alerts" \
    | jq '[.data.alerts[]? | select(.labels.area == "backup") | {alertname:.labels.alertname, state, host:.labels.host, name:.labels.name, repo:.labels.repo}]')"
fi
backup_firing_count="$(jq '[.[] | select((.state | startswith("Normal")) | not)] | length' <<<"${backup_alerts_json}")"
backup_nodata_count="$(jq '[.[] | select((.state | contains("NoData")) and ((.state | startswith("Normal")) | not))] | length' <<<"${backup_alerts_json}")"
jq -r '.[] | select((.state | startswith("Normal")) | not) | [.state, .alertname, (.host // "n/a"), (.name // "n/a"), (.repo // "n/a")] | @tsv' <<<"${backup_alerts_json}" >"${ALERT_ROWS}"
jq -r '.[] | select((.state | contains("NoData")) and ((.state | startswith("Normal")) | not)) | [.state, .alertname, (.host // "n/a"), (.name // "n/a"), (.repo // "n/a")] | @tsv' <<<"${backup_alerts_json}" >"${NODATA_ROWS}"

# Native NixOS services/timers (Dandelion + Mimosa).
failed_json="$(query_vm "node_systemd_unit_state{host=~\"${NODE_BACKUP_HOSTS_REGEX}\",name=~\"${NODE_BACKUP_SERVICES_REGEX}\",state=\"failed\"}")"
failed_count="$(jq '[.data.result[]? | select(.value[1] | tonumber > 0.5)] | length' <<<"${failed_json}")"
jq -r '.data.result[]? | select(.value[1] | tonumber > 0.5) | [.metric.host, .metric.name, .value[1]] | @tsv' <<<"${failed_json}" | sort >"${HISTORICAL_FAILED_ROWS}"

timer_active_json="$(query_vm "node_systemd_unit_state{host=~\"${NODE_BACKUP_HOSTS_REGEX}\",name=~\"${NODE_BACKUP_TIMERS_REGEX}\",state=\"active\"}")"
timer_last_json="$(query_vm "time() - node_systemd_timer_last_trigger_seconds{host=~\"${NODE_BACKUP_HOSTS_REGEX}\",name=~\"${NODE_BACKUP_TIMERS_REGEX}\"}")"
gitea_snapshot_age_json="$(query_vm 'time() - gitea_restic_backup_last_success_timestamp_seconds{host="dandelion"}')"
gitea_snapshot_age="$(jq -r '.data.result[0].value[1] // "n/a"' <<<"${gitea_snapshot_age_json}")"

jq -n -r \
  --argjson active "$(jq '.data.result' <<<"${timer_active_json}")" \
  --argjson age "$(jq '.data.result' <<<"${timer_last_json}")" '
    def key: .metric.host + "|" + .metric.name;
    def map_values($rows): reduce $rows[] as $r ({}; .[$r | key] = ($r.value[1]));
    (map_values($age)) as $age_map |
    $active[]? |
    (key) as $k |
    [.metric.host, .metric.name, .value[1], ($age_map[$k] // "n/a")] | @tsv
  ' | sort >"${HISTORICAL_ROWS}"

historical_total="$(wc -l <"${HISTORICAL_ROWS}" | tr -d ' ')"
historical_active="$(awk -F '\t' '$3 == "1" || $3 == "1.0" {n++} END {print n+0}' "${HISTORICAL_ROWS}")"
historical_inactive=$((historical_total - historical_active))

# Daisy app metrics.
daisy_active_json="$(query_vm 'daisy_backup_timer_active{host="daisy"}')"
daisy_failed_json="$(query_vm 'daisy_backup_service_failed{host="daisy"}')"
daisy_check_json="$(query_vm 'daisy_backup_check_success{host="daisy"}')"
daisy_paused_json="$(query_vm 'daisy_backup_paused{host="daisy"}')"
daisy_age_json="$(query_vm 'time() - daisy_backup_timer_last_trigger_seconds{host="daisy"}')"
daisy_shared_json="$(query_vm 'daisy_backup_shared_contract{host="daisy"}')"
daisy_partial_json="$(query_vm 'daisy_backup_partial_failure{host="daisy"}')"
daisy_snapshot_json="$(query_vm 'daisy_backup_snapshot_success{host="daisy"}')"
daisy_prune_json="$(query_vm 'daisy_backup_prune_success{host="daisy"}')"
daisy_duration_json="$(query_vm 'daisy_backup_last_duration_seconds{host="daisy"}')"
daisy_bytes_json="$(query_vm 'daisy_backup_last_processed_bytes{host="daisy"}')"
daisy_locks_json="$(query_vm 'daisy_backup_repository_lock_count{host="daisy"}')"
daisy_cache_present_json="$(query_vm 'daisy_backup_cache_present{host="daisy"}')"
daisy_cache_mode_json="$(query_vm 'daisy_backup_cache_mode_compliant{host="daisy"}')"
daisy_cache_owner_json="$(query_vm 'daisy_backup_cache_owner_compliant{host="daisy"}')"
daisy_cache_size_json="$(query_vm 'daisy_backup_cache_size_bytes{host="daisy"}')"

daisy_metric_count="$(jq '.data.result | length' <<<"${daisy_active_json}")"
if (( daisy_metric_count > 0 )); then
  jq -n -r \
    --argjson active "$(jq '.data.result' <<<"${daisy_active_json}")" \
    --argjson failed "$(jq '.data.result' <<<"${daisy_failed_json}")" \
    --argjson check "$(jq '.data.result' <<<"${daisy_check_json}")" \
    --argjson paused "$(jq '.data.result' <<<"${daisy_paused_json}")" \
    --argjson age "$(jq '.data.result' <<<"${daisy_age_json}")" \
    --argjson shared "$(jq '.data.result' <<<"${daisy_shared_json}")" \
    --argjson partial "$(jq '.data.result' <<<"${daisy_partial_json}")" \
    --argjson snapshot "$(jq '.data.result' <<<"${daisy_snapshot_json}")" \
    --argjson prune "$(jq '.data.result' <<<"${daisy_prune_json}")" \
    --argjson duration "$(jq '.data.result' <<<"${daisy_duration_json}")" \
    --argjson bytes "$(jq '.data.result' <<<"${daisy_bytes_json}")" \
    --argjson locks "$(jq '.data.result' <<<"${daisy_locks_json}")" \
    --argjson cache_present "$(jq '.data.result' <<<"${daisy_cache_present_json}")" \
    --argjson cache_mode "$(jq '.data.result' <<<"${daisy_cache_mode_json}")" \
    --argjson cache_owner "$(jq '.data.result' <<<"${daisy_cache_owner_json}")" \
    --argjson cache_size "$(jq '.data.result' <<<"${daisy_cache_size_json}")" '
      def key: .metric.app + "|" + .metric.ct_host;
      def map_values($rows): reduce $rows[] as $r ({}; .[$r | key] = ($r.value[1]));
      (map_values($failed)) as $failed_map | (map_values($check)) as $check_map |
      (map_values($paused)) as $paused_map | (map_values($age)) as $age_map |
      (map_values($shared)) as $shared_map | (map_values($partial)) as $partial_map |
      (map_values($snapshot)) as $snapshot_map | (map_values($prune)) as $prune_map |
      (map_values($duration)) as $duration_map | (map_values($bytes)) as $bytes_map |
      (map_values($locks)) as $locks_map | (map_values($cache_present)) as $cache_present_map |
      (map_values($cache_mode)) as $cache_mode_map | (map_values($cache_owner)) as $cache_owner_map |
      (map_values($cache_size)) as $cache_size_map |
      $active[]? | (key) as $k |
      [
        .metric.app, .metric.ct_host, .metric.timer, .metric.service,
        .value[1], ($failed_map[$k] // "n/a"), ($check_map[$k] // "n/a"),
        ($paused_map[$k] // "0"), ($age_map[$k] // "n/a"),
        ($shared_map[$k] // "0"), ($partial_map[$k] // "0"),
        ($snapshot_map[$k] // "0"), ($prune_map[$k] // "0"),
        ($duration_map[$k] // "0"), ($bytes_map[$k] // "0"),
        ($locks_map[$k] // "0"),
        (if (($cache_present_map[$k] // "0") == "1" and ($cache_mode_map[$k] // "0") == "1" and ($cache_owner_map[$k] // "0") == "1") then "1" else "0" end),
        ($cache_size_map[$k] // "0")
      ] | @tsv
    ' | sort >"${DAISY_ROWS}"
else
  : >"${DAISY_ROWS}"
fi

awk -F '\t' '($8 != "1" && $8 != "1.0") && ($10 == "1" || $10 == "1.0") && (($5 != "1" && $5 != "1.0") || ($6 == "1" || $6 == "1.0") || ($7 != "1" && $7 != "1.0") || ($11 == "1" || $11 == "1.0") || ($12 != "1" && $12 != "1.0") || ($13 != "1" && $13 != "1.0") || ($16+0 > 0) || ($17 != "1" && $17 != "1.0")) {print}' "${DAISY_ROWS}" >"${DAISY_PROBLEM_ROWS}"
daisy_total="$(wc -l <"${DAISY_ROWS}" | tr -d ' ')"
daisy_ok="$(awk -F '\t' '(($8 == "1" || $8 == "1.0") || ($10 != "1" && $10 != "1.0") || (($5 == "1" || $5 == "1.0") && ($6 != "1" && $6 != "1.0") && ($7 == "1" || $7 == "1.0") && ($11 != "1" && $11 != "1.0") && ($12 == "1" || $12 == "1.0") && ($13 == "1" || $13 == "1.0") && ($16+0 == 0) && ($17 == "1" || $17 == "1.0"))) {n++} END {print n+0}' "${DAISY_ROWS}")"
daisy_problem_count="$(wc -l <"${DAISY_PROBLEM_ROWS}" | tr -d ' ')"

# Crocus workload metrics.
crocus_active_json="$(query_vm 'crocus_backup_timer_active{host="crocus"}')"
crocus_failed_json="$(query_vm 'crocus_backup_service_failed{host="crocus"}')"
crocus_check_json="$(query_vm 'crocus_backup_check_success{host="crocus"}')"
crocus_paused_json="$(query_vm 'crocus_backup_paused{host="crocus"}')"
crocus_age_json="$(query_vm 'time() - crocus_backup_timer_last_trigger_seconds{host="crocus"}')"

crocus_metric_count="$(jq '.data.result | length' <<<"${crocus_active_json}")"
if (( crocus_metric_count > 0 )); then
  jq -n -r \
    --argjson active "$(jq '.data.result' <<<"${crocus_active_json}")" \
    --argjson failed "$(jq '.data.result' <<<"${crocus_failed_json}")" \
    --argjson check "$(jq '.data.result' <<<"${crocus_check_json}")" \
    --argjson paused "$(jq '.data.result' <<<"${crocus_paused_json}")" \
    --argjson age "$(jq '.data.result' <<<"${crocus_age_json}")" '
      def key: .metric.app + "|" + .metric.ct_host;
      def map_values($rows): reduce $rows[] as $r ({}; .[$r | key] = ($r.value[1]));
      (map_values($failed)) as $failed_map |
      (map_values($check)) as $check_map |
      (map_values($paused)) as $paused_map |
      (map_values($age)) as $age_map |
      $active[]? |
      (key) as $k |
      [
        .metric.app,
        .metric.ct_host,
        .metric.timer,
        .metric.service,
        .metric.repo,
        .value[1],
        ($failed_map[$k] // "n/a"),
        ($check_map[$k] // "n/a"),
        ($paused_map[$k] // "0"),
        ($age_map[$k] // "n/a")
      ] | @tsv
    ' | sort >"${CROCUS_ROWS}"
else
  : >"${CROCUS_ROWS}"
fi

awk -F '\t' '($9 != "1" && $9 != "1.0") && (($6 != "1" && $6 != "1.0") || ($7 == "1" || $7 == "1.0") || ($8 != "1" && $8 != "1.0")) {print}' "${CROCUS_ROWS}" >"${CROCUS_PROBLEM_ROWS}"
crocus_total="$(wc -l <"${CROCUS_ROWS}" | tr -d ' ')"
crocus_ok="$(awk -F '\t' '(($6 == "1" || $6 == "1.0") && ($7 != "1" && $7 != "1.0") && ($8 == "1" || $8 == "1.0")) || ($9 == "1" || $9 == "1.0") {n++} END {print n+0}' "${CROCUS_ROWS}")"
crocus_problem_count="$(wc -l <"${CROCUS_PROBLEM_ROWS}" | tr -d ' ')"

# Monitoring availability and disk usage for Node Exporter hosts.
up_json="$(query_vm "up{job=\"node\",host=~\"${NODE_BACKUP_HOSTS_REGEX}\"}")"
jq -r '.data.result[]? | [.metric.host, .value[1]] | @tsv' <<<"${up_json}" | sort >"${UP_ROWS}"
node_up_count="$(awk -F '\t' '$2 == "1" || $2 == "1.0" {n++} END {print n+0}' "${UP_ROWS}")"
node_down_count="$(awk -F '\t' '$2 != "1" && $2 != "1.0" {n++} END {print n+0}' "${UP_ROWS}")"
expected_native_timers=6
native_timer_missing=$((expected_native_timers - historical_total))
if (( native_timer_missing < 0 )); then
  native_timer_missing=0
fi

disk_json="$(query_vm "100 - (node_filesystem_avail_bytes{job=\"node\",host=~\"${NODE_BACKUP_HOSTS_REGEX}\",mountpoint=\"/\",fstype!~\"tmpfs|overlay\"} / node_filesystem_size_bytes{job=\"node\",host=~\"${NODE_BACKUP_HOSTS_REGEX}\",mountpoint=\"/\",fstype!~\"tmpfs|overlay\"}) * 100")"
jq -r '.data.result[]? | [.metric.host, .value[1]] | @tsv' <<<"${disk_json}" | sort >"${DISK_ROWS}"

# Overall status.
overall="ok"
if (( backup_firing_count > 0 || failed_count > 0 || historical_inactive > 0 || daisy_problem_count > 0 || crocus_problem_count > 0 || (node_up_count > 0 && native_timer_missing > 0) )); then
  overall="critical"
elif (( backup_nodata_count > 0 || daisy_metric_count == 0 || crocus_metric_count == 0 || node_down_count > 0 || native_timer_missing > 0 )); then
  overall="warning"
fi
case "${overall}" in
  ok)
    overall_label="OK"
    overall_sentence="Tous les backups attendus sont conformes. Aucune action requise."
    ;;
  warning)
    overall_label="À surveiller"
    overall_sentence="Aucune panne backup confirmée, mais certaines données de monitoring sont incomplètes."
    ;;
  critical)
    overall_label="Action requise"
    overall_sentence="Une ou plusieurs vérifications backup demandent une intervention."
    ;;
esac

# Plain-text report for stdout and Telegram.
{
  printf 'Rapport backup infra — %s\n' "${week}"
  printf 'Généré le %s par myosotis\n\n' "${now_iso}"
  printf '%s Statut global : %s\n' "$(status_icon "${overall}")" "${overall_label}"
  printf '%s\n\n' "${overall_sentence}"

  echo 'Résumé'
  printf -- '- Alertes actionables : %s\n' "${backup_firing_count}"
  printf -- '- Services backup en échec : %s\n' "${failed_count}"
  printf -- '- Timers directs Dandelion/Mimosa actifs : %s/%s\n' "${historical_active}" "${expected_native_timers}"
  printf -- '- Dernier snapshot cohérent Gitea : il y a %s\n' "$(native_age_label "${gitea_snapshot_age}")"
  if (( daisy_metric_count > 0 )); then
    printf -- '- Backups Daisy conformes : %s/%s\n' "${daisy_ok}" "${daisy_total}"
  else
    printf -- '- Backups Daisy : métriques indisponibles\n'
  fi
  if (( crocus_metric_count > 0 )); then
    printf -- '- Backups Crocus conformes : %s/%s\n' "${crocus_ok}" "${crocus_total}"
  else
    printf -- '- Backups Crocus : métriques indisponibles\n'
  fi
  printf '\n'

  echo 'À traiter'
  if [[ "${overall}" == "ok" ]]; then
    echo '- Rien à signaler ✅'
  else
    if (( backup_firing_count > 0 )); then
      while IFS=$'\t' read -r state alert host unit repo; do
        printf -- '- ❌ Alerte %s : %s (%s / %s / %s)\n' "${state}" "${alert}" "${host}" "${unit}" "${repo}"
      done <"${ALERT_ROWS}"
    fi
    if (( failed_count > 0 )); then
      while IFS=$'\t' read -r host unit _value; do
        printf -- '- ❌ Service en échec : %s / %s\n' "${host}" "${unit}"
      done <"${HISTORICAL_FAILED_ROWS}"
    fi
    if (( node_down_count > 0 )); then
      echo '- ⚠️ Un Node Exporter NixOS est injoignable : état du backup non vérifiable par VictoriaMetrics'
    elif (( native_timer_missing > 0 )); then
      printf -- '- ❌ Timers directs Dandelion/Mimosa manquants : %s/%s exposés\n' "${historical_total}" "${expected_native_timers}"
    fi
    if (( daisy_metric_count == 0 )); then
      echo '- ⚠️ Métriques Daisy indisponibles : vérifier daisy-backup-status-metrics.timer sur daisy'
    elif (( daisy_problem_count > 0 )); then
      while IFS=$'\t' read -r app ct_host _timer _service active failed check _paused age shared partial snapshot prune duration bytes locks cache_ok cache_size; do
        printf -- '- ❌ Daisy %s / %s : active=%s failed=%s check=%s snapshot=%s prune=%s partial=%s locks=%s cache=%s dernier=%s\n' \
          "$(friendly_app "${app}")" "${ct_host}" "${active}" "${failed}" "${check}" "${snapshot}" "${prune}" "${partial}" "${locks}" "${cache_ok}" "$(daisy_age_label "${check}" "${age}")"
      done <"${DAISY_PROBLEM_ROWS}"
    fi
    if (( crocus_metric_count == 0 )); then
      echo '- ⚠️ Métriques Crocus indisponibles : vérifier crocus-backup-status-metrics.timer sur crocus'
    elif (( crocus_problem_count > 0 )); then
      while IFS=$'\t' read -r app ct_host _timer _service _repo active failed check _paused age; do
        printf -- '- ❌ Crocus %s / %s : active=%s failed=%s check=%s dernier=%s\n' "$(friendly_app "${app}")" "${ct_host}" "${active}" "${failed}" "${check}" "$(daisy_age_label "${check}" "${age}")"
      done <"${CROCUS_PROBLEM_ROWS}"
    fi
    if (( backup_nodata_count > 0 )); then
      while IFS=$'\t' read -r state alert host unit repo; do
        printf -- '- ⚠️ NoData : %s (%s / %s / %s / %s)\n' "${alert}" "${state}" "${host}" "${unit}" "${repo}"
      done <"${NODATA_ROWS}"
    fi
  fi
  printf '\n'

  echo 'Backups récents — Daisy'
  if (( daisy_metric_count == 0 )); then
    echo '- ⚠️ métriques Daisy indisponibles'
  else
    while IFS=$'\t' read -r app ct_host _timer _service active failed check paused age shared partial snapshot prune duration bytes locks cache_ok cache_size; do
      row_status="ok"
      age_label="$(daisy_age_label "${check}" "${age}")"
      detail="snapshot=${snapshot} prune=${prune} durée=${duration%.*}s données=$(human_bytes "${bytes}") locks=${locks} cache=$(human_bytes "${cache_size}")"
      if is_one "${paused}"; then
        row_status="info"
        age_label="en pause"
        detail="contrat custom/paused"
      elif ! is_one "${shared}"; then
        row_status="ok"
        age_label="n/a"
        detail="contrat custom — suivi spécifique"
      elif ! is_one "${check}"; then
        row_status="warning"
      elif ! is_one "${active}" || is_one "${failed}" || is_one "${partial}" || ! is_one "${snapshot}" || ! is_one "${prune}" || ! is_one "${cache_ok}" || (( ${locks%.*} > 0 )); then
        row_status="critical"
      fi
      printf -- '- %s %-16s %-9s dernier run: %s — %s\n' "$(status_icon "${row_status}")" "$(friendly_app "${app}")" "${ct_host}" "${age_label}" "${detail}"
    done <"${DAISY_ROWS}"
  fi
  printf '\n'

  echo 'Backups récents — Crocus'
  if (( crocus_metric_count == 0 )); then
    echo '- ⚠️ métriques Crocus indisponibles'
  else
    while IFS=$'\t' read -r app ct_host _timer _service _repo active failed check paused age; do
      row_status="ok"
      age_label="$(daisy_age_label "${check}" "${age}")"
      if is_one "${paused}"; then
        row_status="info"
        age_label="en pause"
      elif ! is_one "${check}"; then
        row_status="warning"
      elif ! is_one "${active}" || is_one "${failed}"; then
        row_status="critical"
      fi
      printf -- '- %s %-24s %-11s dernier run: %s\n' "$(status_icon "${row_status}")" "$(friendly_app "${app}")" "${ct_host}" "${age_label}"
    done <"${CROCUS_ROWS}"
  fi
  printf '\n'

  echo 'Backups directs — Dandelion et Mimosa'
  if (( historical_total == 0 )); then
    echo '- ⚠️ aucun timer Restic natif exposé par Node Exporter'
  else
    while IFS=$'\t' read -r host unit active age; do
      row_status="ok"
      is_one "${active}" || row_status="critical"
      age_label="$(native_age_label "${age}")"
      if [[ "${host}" == dandelion && "${unit}" == gitea-restic-backup.timer && "${gitea_snapshot_age}" != n/a ]]; then
        age_label="$(native_age_label "${gitea_snapshot_age}") (snapshot cohérent)"
      fi
      if [[ "${age_label}" == "n/a" ]]; then
        printf -- '- %s %-32s %-9s dernier déclenchement: n/a (nouveau timer)\n' "$(status_icon "${row_status}")" "$(friendly_unit "${unit}")" "${host}"
      else
        printf -- '- %s %-32s %-9s il y a %s\n' "$(status_icon "${row_status}")" "$(friendly_unit "${unit}")" "${host}" "${age_label}"
      fi
    done <"${HISTORICAL_ROWS}"
  fi
  printf '\n'

  echo 'Notes'
  echo '- Poppy est hors du runtime backup actif ; les métriques de référence sont Daisy, Crocus, Dandelion et Mimosa.'
  echo "- Runbook : hosts/myosotis/alerts-runbook.md"
  echo "- Grafana : ${GRAFANA_PUBLIC_URL}"
} >"${TEXT_REPORT_FILE}"

# HTML report for email.
{
  cat <<EOF
<!doctype html>
<html lang="fr">
<head>
  <meta charset="utf-8">
  <style>
    body { margin:0; padding:0; background:#f6f7fb; color:#172033; font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,Arial,sans-serif; }
    .wrap { max-width:760px; margin:0 auto; padding:24px; }
    .card { background:#ffffff; border:1px solid #e6e8ef; border-radius:18px; padding:22px; box-shadow:0 1px 3px rgba(20,30,50,.05); }
    h1 { margin:0 0 4px; font-size:22px; line-height:1.25; }
    h2 { margin:24px 0 10px; font-size:16px; }
    p { line-height:1.45; }
    .muted { color:#667085; font-size:13px; }
    .status { display:inline-block; margin:18px 0 8px; padding:10px 14px; border-radius:999px; font-weight:700; }
    .status.ok { background:#eaf8ef; color:#176b35; }
    .status.warning { background:#fff7e6; color:#9a5b00; }
    .status.critical { background:#fdecec; color:#a32323; }
    .summary { display:grid; grid-template-columns:repeat(4,minmax(0,1fr)); gap:10px; margin:18px 0; }
    .metric { background:#f8fafc; border:1px solid #edf0f5; border-radius:14px; padding:12px; }
    .metric strong { display:block; font-size:22px; line-height:1; margin-bottom:6px; }
    .metric span { color:#667085; font-size:12px; }
    table { width:100%; border-collapse:collapse; margin-top:8px; }
    th { text-align:left; color:#667085; font-size:12px; font-weight:600; padding:9px 8px; border-bottom:1px solid #edf0f5; }
    td { padding:10px 8px; border-bottom:1px solid #f0f2f6; font-size:14px; }
    tr:last-child td { border-bottom:none; }
    .pill { display:inline-block; padding:3px 8px; border-radius:999px; font-size:12px; font-weight:700; }
    .pill.ok { background:#eaf8ef; color:#176b35; }
    .pill.warning { background:#fff7e6; color:#9a5b00; }
    .pill.critical { background:#fdecec; color:#a32323; }
    .pill.info { background:#eef4ff; color:#2457d6; }
    .attention { margin:0; padding-left:20px; }
    .attention li { margin:7px 0; }
    .note { background:#f8fafc; border:1px solid #edf0f5; border-radius:14px; padding:12px 14px; color:#475467; }
    a { color:#2457d6; text-decoration:none; }
    @media (max-width:640px) { .wrap{padding:12px}.summary{grid-template-columns:repeat(2,minmax(0,1fr))} table{font-size:13px} }
  </style>
</head>
<body>
  <div class="wrap">
    <div class="card">
      <h1>Rapport backup infra — $(html_escape "${week}")</h1>
      <div class="muted">Généré le $(html_escape "${now_iso}") par myosotis</div>
      <div class="status ${overall}">$(status_icon "${overall}") Statut global : $(html_escape "${overall_label}")</div>
      <p>$(html_escape "${overall_sentence}")</p>

      <div class="summary">
        <div class="metric"><strong>$(html_escape "${backup_firing_count}")</strong><span>alertes actionables</span></div>
        <div class="metric"><strong>$(html_escape "${failed_count}")</strong><span>services en échec</span></div>
        <div class="metric"><strong>$(html_escape "${historical_active}/${expected_native_timers}")</strong><span>timers directs Dandelion/Mimosa actifs</span></div>
        <div class="metric"><strong>$(html_escape "${daisy_ok}/${daisy_total}")</strong><span>backups Daisy conformes</span></div>
        <div class="metric"><strong>$(html_escape "${crocus_ok}/${crocus_total}")</strong><span>backups Crocus conformes</span></div>
      </div>

      <h2>À traiter</h2>
EOF

  if [[ "${overall}" == "ok" ]]; then
    echo '      <div class="note">✅ Rien à signaler.</div>'
  else
    echo '      <ul class="attention">'
    if (( backup_firing_count > 0 )); then
      while IFS=$'\t' read -r state alert host unit repo; do
        printf '        <li>❌ Alerte <strong>%s</strong> — %s <span class="muted">(%s / %s / %s)</span></li>\n' \
          "$(html_escape "${state}")" "$(html_escape "${alert}")" "$(html_escape "${host}")" "$(html_escape "${unit}")" "$(html_escape "${repo}")"
      done <"${ALERT_ROWS}"
    fi
    if (( failed_count > 0 )); then
      while IFS=$'\t' read -r host unit _value; do
        printf '        <li>❌ Service en échec : <strong>%s</strong> sur %s</li>\n' "$(html_escape "${unit}")" "$(html_escape "${host}")"
      done <"${HISTORICAL_FAILED_ROWS}"
    fi
    if (( node_down_count > 0 )); then
      echo '        <li>⚠️ Un Node Exporter NixOS est injoignable : état du backup non vérifiable par VictoriaMetrics.</li>'
    elif (( native_timer_missing > 0 )); then
      printf '        <li>❌ Timers directs Dandelion/Mimosa manquants : %s/%s exposés.</li>\n' "${historical_total}" "${expected_native_timers}"
    fi
    if (( daisy_metric_count == 0 )); then
      echo '        <li>⚠️ Métriques Daisy indisponibles : vérifier <code>daisy-backup-status-metrics.timer</code>.</li>'
    elif (( daisy_problem_count > 0 )); then
      while IFS=$'\t' read -r app ct_host _timer _service active failed check _paused age shared partial snapshot prune duration bytes locks cache_ok cache_size; do
        printf '        <li>❌ Daisy <strong>%s</strong> / %s : active=%s failed=%s snapshot=%s prune=%s partial=%s locks=%s cache=%s dernier=%s</li>\n' \
          "$(html_escape "$(friendly_app "${app}")")" "$(html_escape "${ct_host}")" "$(html_escape "${active}")" "$(html_escape "${failed}")" "$(html_escape "${snapshot}")" "$(html_escape "${prune}")" "$(html_escape "${partial}")" "$(html_escape "${locks}")" "$(html_escape "${cache_ok}")" "$(html_escape "$(daisy_age_label "${check}" "${age}")")"
      done <"${DAISY_PROBLEM_ROWS}"
    fi
    if (( crocus_metric_count == 0 )); then
      echo '        <li>⚠️ Métriques Crocus indisponibles : vérifier <code>crocus-backup-status-metrics.timer</code>.</li>'
    elif (( crocus_problem_count > 0 )); then
      while IFS=$'\t' read -r app ct_host _timer _service _repo active failed check _paused age; do
        printf '        <li>❌ Crocus <strong>%s</strong> / %s : active=%s failed=%s check=%s dernier=%s</li>\n' \
          "$(html_escape "$(friendly_app "${app}")")" "$(html_escape "${ct_host}")" "$(html_escape "${active}")" "$(html_escape "${failed}")" "$(html_escape "${check}")" "$(html_escape "$(daisy_age_label "${check}" "${age}")")"
      done <"${CROCUS_PROBLEM_ROWS}"
    fi
    if (( backup_nodata_count > 0 )); then
      while IFS=$'\t' read -r state alert host unit repo; do
        printf '        <li>⚠️ NoData : %s <span class="muted">(%s / %s / %s / %s)</span></li>\n' \
          "$(html_escape "${alert}")" "$(html_escape "${state}")" "$(html_escape "${host}")" "$(html_escape "${unit}")" "$(html_escape "${repo}")"
      done <"${NODATA_ROWS}"
    fi
    echo '      </ul>'
  fi

  cat <<'EOF'
      <h2>Backups récents — Daisy</h2>
      <table>
        <thead><tr><th>Statut</th><th>Application</th><th>CT</th><th>Dernier run</th><th>Snapshot / prune</th><th>Données / cache</th></tr></thead>
        <tbody>
EOF
  if (( daisy_metric_count == 0 )); then
    echo '          <tr><td><span class="pill warning">⚠️</span></td><td colspan="5">Métriques Daisy indisponibles</td></tr>'
  else
    while IFS=$'\t' read -r app ct_host _timer _service active failed check paused age shared partial snapshot prune duration bytes locks cache_ok cache_size; do
      row_status="ok"
      row_label="OK"
      age_label="$(daisy_age_label "${check}" "${age}")"
      outcome_label="snapshot=${snapshot}, prune=${prune}, locks=${locks}"
      size_label="$(human_bytes "${bytes}") / cache $(human_bytes "${cache_size}")"
      if is_one "${paused}"; then
        row_status="info"; row_label="Pause"; age_label="volontairement en pause"; outcome_label="custom/paused"; size_label="n/a"
      elif ! is_one "${shared}"; then
        row_status="ok"; row_label="Custom"; age_label="n/a"; outcome_label="suivi spécifique"; size_label="n/a"
      elif ! is_one "${check}"; then
        row_status="warning"; row_label="Check KO"
      elif ! is_one "${active}" || is_one "${failed}" || is_one "${partial}" || ! is_one "${snapshot}" || ! is_one "${prune}" || ! is_one "${cache_ok}" || (( ${locks%.*} > 0 )); then
        row_status="critical"; row_label="Action"
      fi
      printf '          <tr><td><span class="pill %s">%s %s</span></td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td></tr>\n' \
        "${row_status}" "$(status_icon "${row_status}")" "$(html_escape "${row_label}")" "$(html_escape "$(friendly_app "${app}")")" "$(html_escape "${ct_host}")" "$(html_escape "${age_label}")" "$(html_escape "${outcome_label}")" "$(html_escape "${size_label}")"
    done <"${DAISY_ROWS}"
  fi

  cat <<'EOF'
        </tbody>
      </table>

      <h2>Backups récents — Crocus</h2>
      <table>
        <thead><tr><th>Statut</th><th>Application</th><th>CT</th><th>Dernier run</th></tr></thead>
        <tbody>
EOF
  if (( crocus_metric_count == 0 )); then
    echo '          <tr><td><span class="pill warning">⚠️</span></td><td colspan="3">Métriques Crocus indisponibles</td></tr>'
  else
    while IFS=$'\t' read -r app ct_host _timer _service _repo active failed check paused age; do
      row_status="ok"
      row_label="OK"
      age_label="$(daisy_age_label "${check}" "${age}")"
      if is_one "${paused}"; then row_status="info"; row_label="Pause"; age_label="volontairement en pause"; fi
      if ! is_one "${check}" && ! is_one "${paused}"; then row_status="warning"; row_label="Check KO"; fi
      if ! is_one "${active}" && ! is_one "${paused}" || is_one "${failed}"; then row_status="critical"; row_label="Action"; fi
      printf '          <tr><td><span class="pill %s">%s %s</span></td><td>%s</td><td>%s</td><td>%s</td></tr>\n' \
        "${row_status}" "$(status_icon "${row_status}")" "$(html_escape "${row_label}")" "$(html_escape "$(friendly_app "${app}")")" "$(html_escape "${ct_host}")" "$(html_escape "${age_label}")"
    done <"${CROCUS_ROWS}"
  fi

  cat <<'EOF'
        </tbody>
      </table>

      <h2>Backups directs — Dandelion et Mimosa</h2>
      <table>
        <thead><tr><th>Statut</th><th>Backup</th><th>Host</th><th>Dernier run</th></tr></thead>
        <tbody>
EOF
  if (( historical_total == 0 )); then
    echo '          <tr><td><span class="pill warning">⚠️</span></td><td colspan="3">Aucun timer Restic natif exposé</td></tr>'
  else
    while IFS=$'\t' read -r host unit active age; do
      row_status="ok"
      row_label="OK"
      if ! is_one "${active}"; then row_status="critical"; row_label="Inactif"; fi
      age_label="$(native_age_label "${age}")"
      if [[ "${host}" == dandelion && "${unit}" == gitea-restic-backup.timer && "${gitea_snapshot_age}" != n/a ]]; then
        age_label="$(native_age_label "${gitea_snapshot_age}") (snapshot cohérent)"
      fi
      if [[ "${age_label}" == "n/a" ]]; then
        age_label="nouveau timer — pas encore déclenché par le calendrier"
      else
        age_label="il y a ${age_label}"
      fi
      printf '          <tr><td><span class="pill %s">%s %s</span></td><td>%s</td><td>%s</td><td>%s</td></tr>\n' \
        "${row_status}" "$(status_icon "${row_status}")" "$(html_escape "${row_label}")" "$(html_escape "$(friendly_unit "${unit}")")" "$(html_escape "${host}")" "$(html_escape "${age_label}")"
    done <"${HISTORICAL_ROWS}"
  fi

  cat <<EOF
        </tbody>
      </table>

      <h2>Notes</h2>
      <div class="note">
        <p>$(html_escape "Poppy est hors du runtime backup actif ; les métriques de référence sont Daisy, Crocus, Dandelion et Mimosa.")</p>
        <p>Runbook : <code>hosts/myosotis/alerts-runbook.md</code><br>Grafana : <a href="$(html_escape "${GRAFANA_PUBLIC_URL}")">$(html_escape "${GRAFANA_PUBLIC_URL}")</a></p>
      </div>
    </div>
  </div>
</body>
</html>
EOF
} >"${HTML_REPORT_FILE}"

if [[ "${MODE}" == "--stdout" ]]; then
  cat "${TEXT_REPORT_FILE}"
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
boundary="backup-report-$(date +%s)-$$"

{
  echo "Subject: $(status_icon "${overall}") Rapport backup infra — ${week} — ${overall_label}"
  echo "From: ${gmail_from}"
  echo "To: ${gmail_to}"
  echo "MIME-Version: 1.0"
  echo "Content-Type: multipart/alternative; boundary=\"${boundary}\""
  echo
  echo "--${boundary}"
  echo "Content-Type: text/plain; charset=UTF-8"
  echo "Content-Transfer-Encoding: 8bit"
  echo
  cat "${TEXT_REPORT_FILE}"
  echo
  echo "--${boundary}"
  echo "Content-Type: text/html; charset=UTF-8"
  echo "Content-Transfer-Encoding: 8bit"
  echo
  cat "${HTML_REPORT_FILE}"
  echo
  echo "--${boundary}--"
} >"${EMAIL_FILE}"

curl -fsS --url "smtp://smtp.gmail.com:587" \
  --ssl-reqd \
  --mail-from "${gmail_from}" \
  --mail-rcpt "${gmail_to}" \
  --user "${gmail_from}:${gmail_password}" \
  --upload-file "${EMAIL_FILE}" >/dev/null

curl -fsS -X POST "https://api.telegram.org/bot${telegram_token}/sendMessage" \
  --data-urlencode "chat_id=${telegram_chat_id}" \
  --data-urlencode "text=$(cat "${TEXT_REPORT_FILE}")" >/dev/null

echo "Rapport backup hebdomadaire envoyé par email HTML et Telegram."
