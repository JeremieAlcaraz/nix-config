#!/usr/bin/env bash
set -euo pipefail

PAYLOAD_DIR="${1:-/tmp/browser-platform-gui}"
# shellcheck source=/dev/null
source "$PAYLOAD_DIR/versions.env"
export DEBIAN_FRONTEND=noninteractive
export LANG=C.UTF-8

mapfile -t packages < <(grep -Ev '^[[:space:]]*(#|$)' "$PAYLOAD_DIR/packages.txt")
apt-get update
apt-get install -y "${packages[@]}"

if ! grep -Eq '^en_US.UTF-8[[:space:]]+UTF-8' /etc/locale.gen; then
  printf '%s\n' 'en_US.UTF-8 UTF-8' >>/etc/locale.gen
fi
locale-gen en_US.UTF-8 >/dev/null
update-locale LANG=en_US.UTF-8

install -d -m 0755 /usr/share/keyrings
curl -fsSL https://dl.google.com/linux/linux_signing_key.pub -o /tmp/google-linux-signing-key.pub
gpg --batch --dearmor --yes --output /usr/share/keyrings/google-chrome.gpg /tmp/google-linux-signing-key.pub
fingerprints="$(gpg --show-keys --with-colons /usr/share/keyrings/google-chrome.gpg | awk -F: '$1=="fpr" {print $10}')"
grep -qx "$GOOGLE_LINUX_SIGNING_FINGERPRINT" <<<"$fingerprints"
cat >/etc/apt/sources.list.d/google-chrome.sources <<'EOF'
Types: deb
URIs: https://dl.google.com/linux/chrome-stable/deb/
Suites: stable
Components: main
Architectures: amd64
Signed-By: /usr/share/keyrings/google-chrome.gpg
EOF
rm -f /etc/apt/sources.list.d/google-chrome.list /tmp/google-linux-signing-key.pub
apt-get update
apt-get install -y google-chrome-stable

if ! dpkg-query -W -f='${Version}' kasmvncserver 2>/dev/null | grep -qx "${KASMVNC_VERSION}-1"; then
  curl -fL "$KASMVNC_DEB_URL" -o /tmp/kasmvncserver.deb
  printf '%s  %s\n' "$KASMVNC_DEB_SHA256" /tmp/kasmvncserver.deb | sha256sum -c -
  apt-get install -y /tmp/kasmvncserver.deb
  rm -f /tmp/kasmvncserver.deb
fi

groupadd --system --force browser-platform
if ! getent passwd browser >/dev/null; then
  useradd --system --user-group --home-dir /var/lib/browser-platform --shell /bin/bash browser
fi
usermod -a -G browser-platform,ssl-cert browser
usermod -a -G browser-platform browser-broker
passwd -l browser >/dev/null 2>&1 || true

install -d -o browser -g browser-platform -m 0750 /var/lib/browser-platform
install -d -o browser -g browser-platform -m 0700 /var/lib/browser-platform/.vnc
install -d -o browser -g browser-platform -m 0700 /var/lib/browser-platform/.config
install -d -o browser -g browser-platform -m 0700 /var/lib/browser-platform/.cache
install -d -o browser -g browser-platform -m 0700 /var/lib/browser-platform/.local/share
install -d -o browser -g browser-platform -m 0750 /var/lib/browser-platform/profiles
install -d -o browser -g browser-platform -m 0700 /var/lib/browser-platform/profiles/scraping
install -d -o root -g browser -m 0750 /etc/browser-platform
install -d -o root -g root -m 0755 /usr/local/libexec/browser-platform
install -d -o root -g root -m 0755 /etc/opt/chrome/policies/managed

install -o root -g root -m 0644 "$PAYLOAD_DIR/assets/keyboard-diagnostic.html" /usr/share/kasmvnc/www/keyboard-diagnostic.html
install -o root -g root -m 0755 "$PAYLOAD_DIR/scripts/patch-mac-shortcuts.py" /usr/local/libexec/browser-platform/patch-mac-shortcuts.py
python3 /usr/local/libexec/browser-platform/patch-mac-shortcuts.py --apply
install -o root -g root -m 0644 "$PAYLOAD_DIR/config/kasmvnc.yaml" /etc/kasmvnc/kasmvnc.yaml
install -o root -g root -m 0644 "$PAYLOAD_DIR/config/chrome-policy.json" /etc/opt/chrome/policies/managed/browser-platform.json
install -o root -g root -m 0755 "$PAYLOAD_DIR/scripts/start-kasmvnc.sh" /usr/local/libexec/browser-platform/start-kasmvnc.sh
install -o root -g root -m 0755 "$PAYLOAD_DIR/scripts/stop-kasmvnc.sh" /usr/local/libexec/browser-platform/stop-kasmvnc.sh
install -o root -g root -m 0755 "$PAYLOAD_DIR/scripts/xstartup.sh" /usr/local/libexec/browser-platform/xstartup.sh
install -o root -g root -m 0755 "$PAYLOAD_DIR/scripts/session.sh" /usr/local/libexec/browser-platform/session.sh
install -o root -g root -m 0755 "$PAYLOAD_DIR/scripts/start-chrome.sh" /usr/local/libexec/browser-platform/start-chrome.sh
install -o root -g root -m 0644 "$PAYLOAD_DIR/systemd/browser-gui.service" /etc/systemd/system/browser-gui.service

if [[ ! -s /etc/browser-platform/keyring-password ]]; then
  openssl rand -hex 32 >/etc/browser-platform/keyring-password
fi
chown root:browser /etc/browser-platform/keyring-password
chmod 0640 /etc/browser-platform/keyring-password

if [[ ! -s /var/lib/browser-platform/.kasmpasswd ]]; then
  viewer_password="$(openssl rand -hex 24)"
  printf '%s\n%s\n' "$viewer_password" "$viewer_password" \
    | runuser -u browser -- env HOME=/var/lib/browser-platform \
      /usr/bin/kasmvncpasswd -u browser -r -w /var/lib/browser-platform/.kasmpasswd >/dev/null
  umask 077
  printf 'KASMVNC_USERNAME=browser\nKASMVNC_PASSWORD=%s\n' "$viewer_password" \
    >/etc/browser-platform/kasmvnc-viewer.env
  unset viewer_password
fi
chown browser:browser /var/lib/browser-platform/.kasmpasswd
chmod 0600 /var/lib/browser-platform/.kasmpasswd
chown root:root /etc/browser-platform/kasmvnc-viewer.env
chmod 0600 /etc/browser-platform/kasmvnc-viewer.env

systemctl disable --now lightdm.service >/dev/null 2>&1 || true
systemctl set-default multi-user.target >/dev/null
systemctl daemon-reload
systemctl enable browser-gui.service >/dev/null
systemctl restart browser-gui.service
