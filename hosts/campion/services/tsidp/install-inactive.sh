#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $(id -u) == 0 && $(hostname -s) == campion && $(uname -m) == x86_64 ]]
[[ $(systemd-detect-virt --container) == lxc ]]
exec 9>/run/lock/campion-tsidp-install.lock
flock -n 9
if [[ -e /etc/campion-tsidp/pilot-enabled ]] || systemctl is-active --quiet campion-tsidp || systemctl is-enabled --quiet campion-tsidp; then
  echo 'Refusing inactive staging on an active or enabled pilot' >&2
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
archive="$work/tsidp.tar.gz"
curl -fLsS --proto '=https' --proto-redir '=https' --max-time 120 -o "$archive" \
  https://github.com/tailscale/tsidp/releases/download/v0.0.18/tsidp_0.0.18_linux_amd64.tar.gz
printf '%s  %s\n' de5a05c3cf6ca79f6bc4f9177dadaec588f76b698a706ea41a6c16d10b3fdb50 "$archive" | sha256sum -c -
tar -xOzf "$archive" tsidp > "$work/tsidp"
chmod 0555 "$work/tsidp"
[[ $("$work/tsidp" -version) == 0.0.18 ]]

cat > "$work/campion-tsidp-start" <<'EOF'
#!/bin/sh
set -eu
key=/run/campion-tsidp-enrollment/authkey
if [ -s "$key" ]; then
  set -- -authkey-file="$key"
elif [ ! -s /var/lib/tsidp/tailscaled.state ]; then
  echo 'tsidp: enrolment file and persisted identity both absent' >&2
  exit 1
fi
exec /usr/local/libexec/campion-tsidp/tsidp "$@" \
  -dir=/var/lib/tsidp -hostname=crocus-idp -port=443 \
  -use-local-tailscaled=false -funnel=false -enable-sts=false -local-port=-1 -log=warn
EOF
cat > "$work/campion-tsidp.service" <<'EOF'
[Unit]
Description=Crocus Proxmox tailnet-only OIDC pilot
Wants=network-online.target
After=network-online.target
ConditionPathExists=/etc/campion-tsidp/pilot-enabled

[Service]
User=campion-tsidp
Group=campion-tsidp
ExecStart=/usr/local/libexec/campion-tsidp/campion-tsidp-start
StateDirectory=tsidp
StateDirectoryMode=0700
UMask=0077
Restart=on-failure
RestartSec=15s
NoNewPrivileges=yes
CapabilityBoundingSet=
PrivateTmp=yes
PrivateDevices=yes
ProtectSystem=strict
ProtectHome=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
RestrictSUIDSGID=yes

[Install]
WantedBy=multi-user.target
EOF

bin=/usr/local/libexec/campion-tsidp
unit=/etc/systemd/system/campion-tsidp.service
for target in "$bin" "$bin/tsidp" "$bin/campion-tsidp-start" "$unit" /var/lib/tsidp; do
  [[ ! -L "$target" ]] || { echo "Unexpected symlink: $target" >&2; exit 1; }
done
for pair in "$bin/tsidp" "$bin/campion-tsidp-start" "$unit"; do
  if [[ -e "$pair" ]] && { [[ ! -f "$pair" ]] || ! cmp -s "$work/${pair##*/}" "$pair"; }; then
    echo "Refusing to replace different content at $pair" >&2
    exit 1
  fi
done
if ! getent passwd campion-tsidp >/dev/null; then
  if getent group campion-tsidp >/dev/null; then
    echo 'Refusing to reuse an unexpected campion-tsidp group' >&2
    exit 1
  fi
  useradd --system --user-group --no-create-home --home-dir /var/lib/tsidp --shell /usr/sbin/nologin campion-tsidp
fi
[[ $(id -u campion-tsidp) != 0 && $(id -gn campion-tsidp) == campion-tsidp ]]
install -d -m 0755 "$bin"
install -m 0555 "$work/tsidp" "$bin/tsidp"
install -m 0555 "$work/campion-tsidp-start" "$bin/campion-tsidp-start"
install -m 0644 "$work/campion-tsidp.service" "$unit"
systemd-analyze verify "$unit"
systemctl daemon-reload
if systemctl is-active --quiet campion-tsidp || systemctl is-enabled --quiet campion-tsidp; then
  echo 'Unexpected active or enabled pilot after staging' >&2
  exit 1
fi
printf '%s\n' 'tsidp staged, not enabled, not started'
