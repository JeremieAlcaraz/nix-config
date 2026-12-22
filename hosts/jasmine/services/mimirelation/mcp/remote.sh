# Runs as root on Jasmine, sent by apply.sh. The list of agents (name, SHA-256) arrives on stdin.
# MR_ROOT is empty in production; the tests point it at a temporary folder.
set -euo pipefail
umask 077
action=$1 unit64=$2 agent=${3:-} R=${MR_ROOT:-} name=mimirelation-mcp port=8192
unit=$R/etc/systemd/system/$name.service
dir=$R/etc/$name
password=$R/etc/mimirelation/credentials/agent-password
server=$R/srv/mimirelation/services/mcp/server.mjs

app_healthy() { systemctl is-active --quiet mimirelation.service && curl -fsS -m 3 -o /dev/null http://127.0.0.1:8170/api/health 2>/dev/null; }
code_ready() { [[ -f $server ]]; }
password_ready() { [[ -s $password && ! -L $password ]]; }
port_free() { [[ -z $(ss -ltnH "sport = :$port") ]]; }
absent() { [[ ! -e $unit && ! -L $unit && ! -e $dir && ! -L $dir ]] && ! id "$name" >/dev/null 2>&1; }
# Without a key the tools must be refused, not merely unreachable.
healthy() {
  systemctl is-active --quiet "$name.service" || return 1
  curl -fsS -m 3 -o /dev/null "http://127.0.0.1:$port/health" 2>/dev/null || return 1
  [[ $(curl -s -m 3 -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$port/mcp") == 401 ]]
}
wait_healthy() { for _ in $(seq "${MR_WAIT:-30}"); do healthy && return 0; sleep 1; done; return 1; }
say() { if "$2"; then echo "ok    $1"; else echo "NO    $1"; fi; }
install_agents() {
  cat > "$dir/agents.new"
  if [[ ! -s $dir/agents.new ]] || grep -qvE '^[a-z0-9-]{1,40} [a-f0-9]{64}$' "$dir/agents.new"; then rm -f "$dir/agents.new"; echo 'Refused: unexpected list of agents' >&2; return 1; fi
  chown "root:$name" "$dir/agents.new"; chmod 0640 "$dir/agents.new"; mv -f "$dir/agents.new" "$dir/agents"
}
remove() {
  if [[ -e $unit ]]; then systemctl disable --now "$name.service"; fi
  rm -f "$unit" "$dir/agents" "$dir/agents.new" "$dir/agent-password"
  if [[ -d $dir ]]; then rmdir "$dir"; fi
  systemctl daemon-reload
  if id "$name" >/dev/null 2>&1; then userdel "$name"; fi
}

case $action in
  plan)
    say 'app answers' app_healthy
    say 'app code has the agent server' code_ready
    say 'agent account key is present' password_ready
    if absent; then say 'port 8192 is free' port_free; echo 'ok    nothing installed yet'; else say 'installed and answering' healthy; fi
    exit 0 ;;
  rollback) remove; echo 'Rolled back: the agent server is gone. The app was not touched.'; exit 0 ;;
  agents)
    [[ -d $dir ]] || { echo 'Refused: not installed' >&2; exit 1; }
    install_agents; echo 'Agents updated, effective now.'; exit 0 ;;
  cut)
    grep -q "^$agent " "$dir/agents" 2>/dev/null || { echo "Refused: $agent has no access" >&2; exit 1; }
    # An empty list is valid here: nobody has access any more.
    { grep -v "^$agent " "$dir/agents" || true; } > "$dir/agents.new"
    chown "root:$name" "$dir/agents.new"; chmod 0640 "$dir/agents.new"; mv -f "$dir/agents.new" "$dir/agents"
    echo "$agent is cut, effective now."; exit 0 ;;
  apply) ;;
  *) echo 'unknown action' >&2; exit 2 ;;
esac

absent || { echo 'Refused: already installed, roll back first' >&2; exit 1; }
code_ready || { echo 'Refused: the app code on Jasmine has no agent server' >&2; exit 1; }
password_ready || { echo 'Refused: the agent account key is missing' >&2; exit 1; }
port_free || { echo "Refused: port $port is in use" >&2; exit 1; }
app_healthy || { echo 'Refused: the app does not answer' >&2; exit 1; }

undo() { trap - ERR; if remove; then echo 'Failed: everything was removed again.' >&2; else echo 'FAILED, and the removal is INCOMPLETE.' >&2; fi; exit 1; }
trap undo ERR
useradd --system --user-group --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin "$name"
install -d -o root -g "$name" -m 0750 "$dir"
install_agents
# A copy, because the original folder also holds the owner's key. Roll back and apply again after a key change.
install -o "$name" -g "$name" -m 0600 "$password" "$dir/agent-password"
base64 -d <<<"$unit64" > "$unit"
chmod 0644 "$unit"
systemctl daemon-reload
systemctl enable --now "$name.service"
wait_healthy
echo 'Applied: the agent server answers on loopback and refuses calls without a key.'
