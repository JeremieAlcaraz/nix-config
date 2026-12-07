#!/usr/bin/env python3
"""Converge Hermes .env secrets on Hyacinth from 1Password (infra#902).

Runs on Marigold inside the authenticated `op-work` tmux session. Values travel only
through process memory and SSH stdin; never argv, stdout, logs or local files.
Only declared keys are touched; other lines keep their order and content.
Never restarts the gateway; reports whether a restart is needed.
"""
import os, shlex, base64, json, subprocess, sys
from pathlib import Path

DECLARATION = Path(__file__).resolve().parents[1] / "services/hermes-gateway/hermes-env-secrets.json"
# Same path as the other Hyacinth helpers: Proxmox node, then pct exec into the CT.
CTID = os.environ.get("HYACINTH_CTID", "136")
NODE = os.environ.get("HYACINTH_PROXMOX_NODE", "crocus")
SSH = ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", NODE]

REMOTE = r'''
import hashlib, json, os, sys, tempfile, time
req = json.load(sys.stdin); path = req["env_path"]; values = req["values"]; apply = req["apply"]
lines = open(path).read().splitlines()
def parse(l):
    if "=" not in l or l.lstrip().startswith("#"): return None, None
    k, v = l.split("=", 1); v = v.strip()
    if len(v) >= 2 and v[0] == v[-1] and v[0] in "\"'": v = v[1:-1]
    return k.strip(), v
h = lambda v: hashlib.sha256(v.encode()).hexdigest()[:12]
seen, out, status = set(), [], {}
for l in lines:
    k, v = parse(l)
    if k in values and k not in seen:
        seen.add(k); same = v == values[k]
        status[k] = "unchanged" if same else "changed %s->%s" % (h(v), h(values[k]))
        out.append(l if same else "%s=%s" % (k, values[k]))
    elif k in values:
        status[k + "(duplicate line dropped)"] = "changed"
    else:
        out.append(l)
for k in values:
    if k not in seen:
        status[k] = "added"; out.append("%s=%s" % (k, values[k]))
changed = [k for k, s in status.items() if s != "unchanged"]
for k in sorted(status): print("  %-22s %s" % (k, status[k]))
if apply and changed:
    backup = "%s.before-env-secrets-%s" % (path, time.strftime("%Y%m%dT%H%M%SZ", time.gmtime()))
    fd = os.open(backup, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w") as f: f.write(open(path).read())
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".env.")
    with os.fdopen(fd, "w") as f: f.write("\n".join(out) + "\n")
    os.chmod(tmp, 0o600); os.replace(tmp, path)
    print("APPLIED; backup %s; restart hermes-gateway to load the new values" % backup)
elif changed:
    print("DRY RUN: %d change(s) would be written; a gateway restart would then be needed" % len(changed))
else:
    print("NO CHANGE: .env already matches 1Password; no restart needed")
'''

def op_env():
    """Service account `agents` from the Keychain when present, else the 1Password app (infra#954)."""
    env = dict(os.environ)
    if not env.get("OP_SERVICE_ACCOUNT_TOKEN"):
        r = subprocess.run(["/usr/bin/security", "find-generic-password", "-s", "op-service-account", "-a", "agents", "-w"],
                           capture_output=True, text=True)
        if r.returncode == 0 and r.stdout.strip():
            env["OP_SERVICE_ACCOUNT_TOKEN"] = r.stdout.strip()
    return env


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "dry-run"
    if mode not in ("dry-run", "apply"):
        sys.exit("usage: hermes-env-secrets.py [dry-run|apply]")
    decl = json.loads(DECLARATION.read_text())
    values = {}
    for key, ref in decl["keys"].items():
        r = subprocess.run(["op", "read", "--account", decl["account"], ref], capture_output=True, text=True, env=op_env())
        v = r.stdout.strip()
        if r.returncode != 0 or not v or "\n" in v:
            sys.exit("cannot read a single-line value for %s from 1Password; nothing sent" % key)
        values[key] = v
    payload = json.dumps({"env_path": decl["env_path"], "values": values, "apply": mode == "apply"})
    code = base64.b64encode(REMOTE.encode()).decode()
    remote_cmd = "python3 -c \"import base64; exec(base64.b64decode('%s'))\"" % code
    if not CTID.isdigit():
        sys.exit("invalid HYACINTH_CTID")
    r = subprocess.run(SSH + ["pct exec %s -- sh -c %s" % (CTID, shlex.quote(remote_cmd))], input=payload, text=True)
    sys.exit(r.returncode)

if __name__ == "__main__":
    main()
