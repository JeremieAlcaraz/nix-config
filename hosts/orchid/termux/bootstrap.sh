#!/data/data/com.termux/files/usr/bin/sh
set -eu

if [ -z "${ORCHID_SSH_PUBLIC_KEY:-}" ]; then
  echo "ORCHID_SSH_PUBLIC_KEY is required" >&2
  exit 2
fi

pkg update -y
pkg install -y openssh termux-api tmux

mkdir -p "$HOME/.ssh"
grep -qxF "$ORCHID_SSH_PUBLIC_KEY" "$HOME/.ssh/authorized_keys" 2>/dev/null || printf '%s\n' "$ORCHID_SSH_PUBLIC_KEY" >> "$HOME/.ssh/authorized_keys"
chmod 700 "$HOME/.ssh"
chmod 600 "$HOME/.ssh/authorized_keys"

mkdir -p "$HOME/.termux/boot"
cat > "$HOME/.termux/boot/start-sshd" <<'SCRIPT'
#!/data/data/com.termux/files/usr/bin/sh
LOG="$HOME/.termux/boot/start-sshd.log"
{
  echo "--- boot $(date) ---"
  /data/data/com.termux/files/usr/bin/termux-wake-lock || true
  sleep 10
  if /data/data/com.termux/files/usr/bin/pgrep -x sshd >/dev/null 2>&1; then
    echo "sshd already running"
  else
    echo "starting sshd"
    /data/data/com.termux/files/usr/bin/sshd -D >/dev/null 2>&1 &
    echo "sshd pid=$!"
  fi
  if [ -x /data/data/com.termux/files/usr/bin/tmux ]; then
    /data/data/com.termux/files/usr/bin/tmux new-session -d -s phone 2>/dev/null || true
    /data/data/com.termux/files/usr/bin/tmux ls 2>/dev/null || true
  else
    echo "tmux not installed"
  fi
  /data/data/com.termux/files/usr/bin/pgrep -a sshd || true
} >> "$LOG" 2>&1
SCRIPT
chmod +x "$HOME/.termux/boot/start-sshd"

sshd || true
tmux new-session -d -s phone 2>/dev/null || true

echo "DONE"
echo "Termux user: $(whoami)"
