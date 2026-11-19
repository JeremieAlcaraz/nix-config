#!/usr/bin/env bash
# Install the pinned Plannotator Linux binary on the Hyacinth CT (infra#901).
# The binary is built by the plannotator release factory (ops/factory.py) and published
# as an asset of a Gitea release; services/plannotator-inbox/release.json pins tag, asset and
# SHA-256. Downloaded with the operator tea token, verified, then pushed into the CT.
# Idempotent: an installed binary with the pinned SHA-256 is left untouched. Same guards
# as the factory deploy: Hermes wrapper lock, refusal during a Plannotator session and the
# previous binary kept under /usr/local/share/plannotator/releases/<id>/.
# shellcheck disable=SC2029 # Validated values are intentionally expanded before remote pct execution.
set -euo pipefail

CTID="${HYACINTH_CTID:-136}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
PIN="$ROOT/hosts/hyacinth/services/plannotator-inbox/release.json"
TEA_CONFIG="${TEA_CONFIG:-$HOME/.config/tea/config.yml}"

log() { printf '[hyacinth-plannotator] %s\n' "$*"; }
fail() { printf '[hyacinth-plannotator] ERROR: %s\n' "$*" >&2; exit 1; }
[[ "$CTID" =~ ^[0-9]+$ ]] || fail "invalid HYACINTH_CTID"

pin_values="$(python3 -I - "$PIN" <<'PY'
import json, re, sys
d = json.load(open(sys.argv[1]))
assert re.fullmatch(r"[\w.-]+/[\w.-]+", d["repository"])
assert re.fullmatch(r"[\w.+-]+", d["tag"]) and re.fullmatch(r"[\w.+-]+", d["asset"])
assert re.fullmatch(r"[a-f0-9]{64}", d["sha256"]) and re.fullmatch(r"[0-9a-zA-Z.+-]+", d["version"])
print(d["repository"], d["tag"], d["asset"], d["sha256"], d["version"])
PY
)"
read -r REPO TAG ASSET SHA VERSION <<< "$pin_values"
ssh "$PROXMOX_NODE" "pct status ${CTID} | grep -q 'status: running'" || fail "CT ${CTID} is not running on ${PROXMOX_NODE}"

installed="$(ssh "$PROXMOX_NODE" "pct exec ${CTID} -- sh -c 'sha256sum /usr/local/bin/plannotator 2>/dev/null | cut -d\" \" -f1'" || true)"
if [ "$installed" = "$SHA" ]; then
  log "plannotator ${VERSION} already installed on CT ${CTID}"
  exit 0
fi

PRIVATE="$(mktemp -d)"
trap 'rm -rf "$PRIVATE"' EXIT
chmod 0700 "$PRIVATE"
log "downloading ${REPO} release ${TAG} asset ${ASSET}"
python3 -I - "$TEA_CONFIG" "$REPO" "$TAG" "$ASSET" "$PRIVATE/plannotator" <<'PY'
import json, re, sys, urllib.parse, urllib.request
config, repo, tag, asset, out = sys.argv[1:]
text = open(config).read()
url = re.search(r"^\s*url:\s*'?([^'\s]+)'?\s*$", text, re.M).group(1).rstrip("/")
# Quoted or bare value; anchored so refresh_token never matches.
token = re.search(r"^\s*token:\s*'?([^'\s]+)'?\s*$", text, re.M).group(1)
expected_origin = 'https://host.tailnet.example'
if url != expected_origin:
    raise SystemExit('Unexpected Gitea origin in tea configuration')
class SameOriginRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        parsed = urllib.parse.urlsplit(newurl)
        if f'{parsed.scheme}://{parsed.netloc}' != expected_origin:
            raise ValueError('Refusing cross-origin Gitea redirect')
        return super().redirect_request(req, fp, code, msg, headers, newurl)
opener = urllib.request.build_opener(SameOriginRedirect())
headers = {"Authorization": "token " + token}
req = urllib.request.Request(f"{url}/api/v1/repos/{repo}/releases/tags/{tag}", headers=headers)
release = json.load(opener.open(req, timeout=30))
match = [a for a in release["assets"] if a["name"] == asset]
assert len(match) == 1, "asset not found in release"
req = urllib.request.Request(f"{url}/api/v1/repos/{repo}/releases/{release['id']}/assets/{match[0]['id']}", headers=headers)
meta = json.load(opener.open(req, timeout=30))
download_url = meta["browser_download_url"]
parsed = urllib.parse.urlsplit(download_url)
if f'{parsed.scheme}://{parsed.netloc}' != expected_origin:
    raise SystemExit('Unexpected release asset origin')
req = urllib.request.Request(download_url, headers=headers)
with opener.open(req, timeout=300) as r, open(out, "wb") as f:
    while chunk := r.read(1 << 20):
        f.write(chunk)
PY
[ "$(shasum -a 256 "$PRIVATE/plannotator" | cut -d' ' -f1)" = "$SHA" ] || fail "downloaded asset SHA-256 mismatch"
chmod 0755 "$PRIVATE/plannotator"

log "installing plannotator ${VERSION} on CT ${CTID}"
STAGE="/var/tmp/plannotator-infra-$(date -u +%Y%m%dT%H%M%SZ)-$$"
COPYFILE_DISABLE=1 tar --no-xattrs --format ustar -C "$PRIVATE" -cf - plannotator \
  | ssh "$PROXMOX_NODE" "pct exec ${CTID} -- sh -c 'umask 077; mkdir $STAGE && tar -xf - -C $STAGE'"
ssh "$PROXMOX_NODE" "pct exec ${CTID} -- python3 -I - '$STAGE' '$SHA' '$VERSION'" <<'PY'
import fcntl, hashlib, json, pathlib, shutil, subprocess, sys, time
stage_dir, sha, version = sys.argv[1:]
stage = pathlib.Path(stage_dir, 'plannotator')
try:
    assert hashlib.sha256(stage.read_bytes()).hexdigest() == sha, 'staged checksum mismatch'
    stage.chmod(0o755)
    assert subprocess.check_output([str(stage), '--version'], text=True).strip() == 'plannotator ' + version, 'staged version mismatch'
    lock = open('/run/lock/hermes-plannotator.lock', 'a')
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    if subprocess.run(['pgrep', '-x', 'plannotator'], stdout=subprocess.DEVNULL).returncode == 0:
        raise SystemExit('A Plannotator session is running; retry later')
    dest = pathlib.Path('/usr/local/bin/plannotator')
    info = pathlib.Path('/usr/local/share/plannotator/build-info')
    ident = time.strftime('%Y%m%dT%H%M%SZ', time.gmtime()) + '-infra'
    receipt = pathlib.Path('/usr/local/share/plannotator/releases') / ident
    receipt.mkdir(parents=True, exist_ok=False)
    if dest.exists():
        shutil.copy2(dest, receipt / 'previous-binary')
    if info.exists():
        shutil.copy2(info, receipt / 'previous-build-info')
    # Same filesystem as the installed binary, so the rename is atomic.
    nxt = dest.with_name('.plannotator-' + ident)
    shutil.copy2(stage, nxt)
    nxt.replace(dest)
    info.write_text(json.dumps(dict(version=version, sha256=sha, deployment=ident)) + '\n')
    assert subprocess.check_output([str(dest), '--version'], text=True).strip() == 'plannotator ' + version
    (receipt / 'receipt.json').write_text(json.dumps(dict(status='deployed', version=version, sha256=sha)))
    print('installed', version, 'receipt', receipt)
finally:
    shutil.rmtree(stage_dir, ignore_errors=True)
PY

log "validating installed CLI"
ssh "$PROXMOX_NODE" "pct exec ${CTID} -- sh -c '/usr/local/bin/plannotator --help | grep -q \"plannotator annotate\"'"
log "installed /usr/local/bin/plannotator ${VERSION}"
