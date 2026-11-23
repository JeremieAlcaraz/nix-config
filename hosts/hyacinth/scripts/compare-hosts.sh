#!/usr/bin/env bash
# Read-only structural comparison of two Hyacinth CTs (infra#901): packages, binaries and
# versions, units/timers, listeners, file layout under /root, /opt, /usr/local, /etc and
# /var/lib, HERMES_HOME layout and .env KEY NAMES. Never prints secret values or file
# contents. Usage: compare-hosts.sh <REFERENCE_CTID> <CANDIDATE_CTID> (no defaults: CT ids are
# reused, e.g. 113 is no longer Hyacinth since 2026-11-22; both CTs must report hostname hyacinth*).
# Exit 0 when identical, 1 when they differ (the diff is printed with a short legend).
set -euo pipefail
[[ $# -eq 2 ]] || { echo "Usage: compare-hosts.sh <REFERENCE_CTID> <CANDIDATE_CTID>" >&2; exit 2; }
REF="$1" CAND="$2"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
for c in "$REF" "$CAND"; do [[ "$c" =~ ^[0-9]+$ ]] || { echo "invalid CT id: $c" >&2; exit 2; }; done
for c in "$REF" "$CAND"; do
  # shellcheck disable=SC2029 # Validated CT id expanded before remote pct call.
  name=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$PROXMOX_NODE" "pct config $c" | awk '/^hostname:/ {print $2}')
  [[ "$name" == hyacinth* ]] || { echo "CT $c is '${name:-unknown}', not a Hyacinth CT; refusing" >&2; exit 2; }
done
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
inventory() {
  # shellcheck disable=SC2029 # Validated CT id expanded before remote pct execution.
  ssh -o BatchMode=yes -o ConnectTimeout=10 "$PROXMOX_NODE" "pct exec $1 -- bash -s" <<'REMOTE'
set -uo pipefail
export LC_ALL=C
export PATH=/root/.local/bin:/root/.hermes/node/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
echo "## os"; . /etc/os-release; echo "$PRETTY_NAME"; uname -r
echo "## apt-manual"; apt-mark showmanual | sort
echo "## bins"; for b in hermes node npm npx agent-browser camofox-browser plannotator hermes-plannotator-annotate ntn gog beeper beeper-cli tea uv restic rclone ffmpeg rg gh jq git python3 tailscale sqlite3 flock curl; do p=$(command -v $b 2>/dev/null); if [ -n "$p" ]; then v=$($b --version 2>/dev/null | head -1 | cut -c1-60); echo "$b: $p | $v"; else echo "$b: MISSING"; fi; done
echo "## local-bin"; ls -1 /root/.local/bin 2>/dev/null; echo "## usr-local-bin"; ls -1 /usr/local/bin
echo "## npm-global"; ls -1 /root/.hermes/node/lib/node_modules 2>/dev/null; ls -1 /root/.hermes/node/lib/node_modules/@* 2>/dev/null
echo "## units"; systemctl list-unit-files --state=enabled --no-legend | awk '{print $1}' | sort
echo "## timers"; systemctl list-timers --all --no-legend | awk '{print $(NF-1)}' | sort
echo "## custom-units"; ls -1 /etc/systemd/system/*.service /etc/systemd/system/*.timer 2>/dev/null
echo "## hermes"; readlink /root/.local/bin/hermes; cat /root/c/hermes-agent/VERSION 2>/dev/null; git -C /root/.hermes rev-parse --short HEAD; ls /root/.hermes | sort
echo "## env-keys"; grep -v "^#" /root/.hermes/.env | grep = | cut -d= -f1 | sort
echo "## ssh"; ls -1 /root/.ssh; grep -i '^Host ' /root/.ssh/config
echo "## crontab"; crontab -l 2>/dev/null
echo "## browsers"; ls /root/.agent-browser/browsers 2>/dev/null
echo "## pipx/uv tools"; ls /root/.local/share/uv/tools 2>/dev/null; ls /root/.local/pipx/venvs 2>/dev/null
echo "## config-dirs"; ls -1a /root/.config 2>/dev/null
echo "## opt"; ls -1 /opt /opt/* 2>/dev/null
echo "## usr-local"; for d in bin sbin lib libexec share etc; do echo "# $d"; ls -1 /usr/local/$d 2>/dev/null; done
echo "## var-lib-custom"; ls -1 /var/lib | grep -v -E '^(apt|dpkg|systemd|ucf|pam|misc|python|private|dhcp|sudo|vim|polkit-1|shells.state|man-db|tailscale|lastlog|wtmpdb|dbus|os-prober|logrotate|sgml-base|xml-core|fontconfig|postfix|ca-certificates)$'
echo "## etc-custom-dirs"; ls -1d /etc/hermes* /etc/hyacinth* /etc/restic* /etc/beeper* /etc/gog* /etc/infra* /etc/tailscale-template /etc/plannotator* 2>/dev/null
echo "## systemd-dropins"; find /etc/systemd/system -name '*.d' -type d
echo "## root-top"; ls -1a /root
echo "## root-c"; ls -1 /root/c
echo "## root-local-share"; ls -1 /root/.local/share 2>/dev/null
echo "## root-local-state"; ls -1 /root/.local/state 2>/dev/null
echo "## hermes-untracked-not-ignored"; git -C /root/.hermes status --porcelain --ignored=matching 2>/dev/null | grep '^!!' | sed 's/^!! //' | sort
echo "## cron"; ls -1 /etc/cron.d /var/spool/cron/crontabs 2>/dev/null
echo "## listen"; ss -ltnH | awk '{print $4}' | sort -u
echo "## pip-system"; pip3 list --user 2>/dev/null | tail -n +3 | awk '{print $1}'
echo "## agent-tools"; ls -1 /opt/infra/agent-tools 2>/dev/null
echo "## tirith"; f=/root/.hermes/bin/tirith; [ -x "$f" ] && { "$f" --version 2>/dev/null || echo "tirith: not runnable"; }
echo "## desktop-backend"; ls -1 /etc/hermes-desktop-backend 2>/dev/null; [ -f /var/lib/hermes-desktop-backend/web-dist/index.html ] && echo web-dist
echo "## plannotator-state"; ls -1 /root/.plannotator 2>/dev/null
REMOTE
}
inventory "$REF" >"$tmp/ref"
inventory "$CAND" >"$tmp/cand"
if diff -u --label "CT$REF" --label "CT$CAND" "$tmp/ref" "$tmp/cand"; then
  echo "CT$REF and CT$CAND are structurally identical"
else
  echo "(- only on CT$REF, + only on CT$CAND)"; exit 1
fi
