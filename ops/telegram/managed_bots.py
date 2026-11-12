#!/usr/bin/env python3
"""Per-host Telegram bots managed by the fleet manager bot (infra#881).

Telegram lets only a user account create or delete a bot. The owner confirms
creation with one tap on a t.me/newbot link; this tool does everything else:
wait for the manager's `managed_bot` update, fetch the token, restrict access
to the owner, store it in 1Password and verify. Tokens stay in memory: never in
argv, stdout, logs or receipts. `op` must run inside a tmux session.
"""
from __future__ import annotations

import argparse
import base64
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

OP_ACCOUNT = "my.1password.eu"
VAULT = "Personal"
MANAGER_USERNAME = "jeremie_fleet_bot"
MANAGER_REF = f"op://{VAULT}/telegram-fleet-manager-bot/credential"
OWNER_ID = 1424968037
API = "https://api.telegram.org/bot{}/{}"
RECEIPTS = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state")) / "infra/telegram-bots"
HOST_RE = re.compile(r"^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$")
USERNAME_RE = re.compile(r"^[A-Za-z][A-Za-z0-9_]{3,30}bot$", re.IGNORECASE)


class BotError(Exception):
    def __init__(self, code: str, detail: str | None = None):
        super().__init__(code)
        self.code = code
        self.detail = detail


def require(test: bool, code: str) -> None:
    if not test:
        raise BotError(code)


def item_name(host: str) -> str:
    require(bool(HOST_RE.match(host)), "INVALID_HOST")
    return f"telegram-{host}-pi-bot"


def creation_link(username: str, name: str) -> str:
    require(bool(USERNAME_RE.match(username)), "INVALID_USERNAME")
    require(0 < len(name) <= 64 and "\n" not in name, "INVALID_NAME")
    return f"https://t.me/newbot/{MANAGER_USERNAME}/{username}?" + urllib.parse.urlencode({"name": name})


def http_call(token: str, method: str, params: dict) -> dict:
    data = urllib.parse.urlencode(
        {k: json.dumps(v) if isinstance(v, (list, dict, bool)) else v for k, v in params.items()}
    ).encode()
    try:
        with urllib.request.urlopen(urllib.request.Request(API.format(token, method), data=data), timeout=40) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        # Only the status code leaves this function: the URL carries the token.
        return {"ok": False, "error_code": e.code}
    except (urllib.error.URLError, TimeoutError, OSError):
        return {"ok": False, "error_code": "transport"}


def classify_op_error(returncode: int, message: str) -> BotError:
    if re.search(r"isn't an item|not found|no item", message, re.IGNORECASE):
        return BotError("OP_ITEM_NOT_FOUND")
    safe = re.sub(r"\b\d{6,12}:[A-Za-z0-9_-]{20,}\b", "[redacted]", message)
    safe = re.sub(r"(?<![A-Za-z0-9])[A-Za-z0-9_-]{32,}(?![A-Za-z0-9])", "[redacted]", safe)
    safe = " ".join(safe.split())[:240]
    if "template" in message.lower():
        return BotError("OP_TEMPLATE_ERROR", safe)
    if re.search(r"invalid.*(field|category)|unknown.*(field|category)|schema", message, re.IGNORECASE):
        return BotError("OP_ITEM_SCHEMA_ERROR", safe)
    if re.search(r"network|connection|timed out", message, re.IGNORECASE):
        return BotError("OP_TRANSPORT_ERROR", safe)
    return BotError(f"OP_COMMAND_FAILED_{returncode}", safe)


def op_run(args: list[str], stdin: str | None = None) -> str:
    require(bool(os.environ.get("TMUX")), "OP_TMUX_REQUIRED")
    try:
        return subprocess.run(
            ["op", *args, "--account", OP_ACCOUNT], input=stdin, capture_output=True, text=True, check=True, timeout=60
        ).stdout
    except subprocess.CalledProcessError as e:
        raise classify_op_error(e.returncode, e.stderr or "") from None
    except subprocess.TimeoutExpired:
        raise BotError("OP_COMMAND_FAILED") from None


def op_create_template(document: dict) -> str:
    """Provide template JSON over a private inherited fd, never argv or stdin."""
    require(bool(os.environ.get("TMUX")), "OP_TMUX_REQUIRED")
    read_fd, write_fd = os.pipe()
    try:
        os.set_inheritable(read_fd, True)
        with os.fdopen(write_fd, "wb", closefd=True) as stream:
            stream.write(json.dumps(document).encode())
        write_fd = -1
        try:
            return subprocess.run(
                ["op", "item", "create", "--template", f"/dev/fd/{read_fd}", "--vault", VAULT,
                 "--account", OP_ACCOUNT, "--format", "json"],
                stdin=subprocess.DEVNULL, pass_fds=(read_fd,), capture_output=True, text=True, check=True, timeout=60
            ).stdout
        except subprocess.CalledProcessError as e:
            raise classify_op_error(e.returncode, e.stderr or "") from None
        except subprocess.TimeoutExpired:
            raise BotError("OP_CREATE_UNCERTAIN") from None
    finally:
        os.close(read_fd)
        if write_fd != -1:
            os.close(write_fd)


REMOTE_CALL = r'''import json,sys,urllib.parse,urllib.request,urllib.error
x=json.load(sys.stdin); token=x["token"]; method=x["method"]; params=x["params"]
data=urllib.parse.urlencode({k:json.dumps(v) if isinstance(v,(list,dict,bool)) else v for k,v in params.items()}).encode()
try:
 with urllib.request.urlopen(urllib.request.Request("https://api.telegram.org/bot"+token+"/"+method,data=data),timeout=40) as r: print(json.dumps(json.load(r)))
except urllib.error.HTTPError as e: print(json.dumps({"ok":False,"error_code":e.code}))
except Exception: print(json.dumps({"ok":False,"error_code":"transport"}))
'''


def ssh_telegram_call(token: str, method: str, params: dict) -> dict:
    """Use Jasmine's working DNS/TLS path; credentials travel only in SSH stdin."""
    payload = json.dumps({"token": token, "method": method, "params": params})
    try:
        encoded = base64.b64encode(REMOTE_CALL.encode()).decode()
        remote_command = f"python3 -c 'import base64;exec(base64.b64decode(\"{encoded}\"))'"
        r = subprocess.run(["ssh", "mimirelation", remote_command], input=payload,
                           capture_output=True, text=True, timeout=50, check=True)
        return json.loads(r.stdout)
    except (subprocess.SubprocessError, ValueError):
        return {"ok": False, "error_code": "transport"}


class Fleet:
    def __init__(self, call=ssh_telegram_call, op=op_run, create=op_create_template, sleep=time.sleep, clock=time.time):
        self.call, self.op, self.create, self.sleep, self.clock = call, op, create, sleep, clock
        self._manager: str | None = None

    @property
    def manager(self) -> str:
        if self._manager is None:
            token = self.op(["read", MANAGER_REF]).strip()
            require(bool(token), "MANAGER_TOKEN_MISSING")
            self._manager = token
        return self._manager

    def api(self, method: str, **params) -> dict:
        return self.call(self.manager, method, params)

    # 1Password, exact items only.
    def item_absent(self, title: str) -> None:
        try:
            self.op(["item", "get", title, "--vault", VAULT, "--format", "json"])
        except BotError as e:
            if e.code == "OP_ITEM_NOT_FOUND":
                return
            raise
        raise BotError("OP_ITEM_ALREADY_EXISTS")

    def store(self, title: str, token: str, bot: dict, host: str) -> str:
        document = {
            "title": title,
            "category": "API_CREDENTIAL",
            "urls": [{"href": f"https://t.me/{bot['username']}", "primary": True}],
            "fields": [
                {"id": "credential", "label": "credential", "type": "CONCEALED", "value": token},
                {"id": "username", "label": "username", "type": "STRING", "value": bot["username"]},
                {"id": "notesPlain", "label": "notesPlain", "type": "STRING", "purpose": "NOTES",
                 "value": f"Pi Telegram bot of host {host}, managed by @{MANAGER_USERNAME} (infra ops/telegram)."},
            ],
        }
        try:
            created = json.loads(self.create(document))
        except BotError as e:
            if e.code.startswith("OP_COMMAND_FAILED") or e.code in {"OP_TEMPLATE_ERROR", "OP_ITEM_SCHEMA_ERROR", "OP_TRANSPORT_ERROR"}:
                raise
            raise BotError("OP_CREATE_UNCERTAIN") from None
        except ValueError:
            raise BotError("OP_CREATE_UNCERTAIN") from None
        require(isinstance(created.get("id"), str), "OP_CREATE_UNCERTAIN")
        stored = self.op(["read", f"op://{VAULT}/{created['id']}/credential"]).strip()
        require(stored == token, "OP_POSTFLIGHT_FAILED")
        return created["id"]

    # Telegram.
    def await_creation(self, username: str, timeout: int) -> dict:
        deadline, offset = self.clock() + timeout, None
        while self.clock() < deadline:
            params = {"timeout": 25, "allowed_updates": ["managed_bot"]}
            if offset is not None:
                params["offset"] = offset
            r = self.api("getUpdates", **params)
            if not r.get("ok"):
                require(r.get("error_code") == "transport", f"GET_UPDATES_{r.get('error_code')}")
                self.sleep(5)
                continue
            for update in r["result"]:
                offset = update["update_id"] + 1
                event = update.get("managed_bot")
                if event and event["bot"].get("username", "").lower() == username.lower():
                    require(event["user"]["id"] == OWNER_ID, "CREATOR_IS_NOT_OWNER")
                    # Acknowledge the update so a later run does not see it again.
                    self.api("getUpdates", offset=offset, timeout=0, allowed_updates=["managed_bot"])
                    return {"id": event["bot"]["id"], "username": event["bot"]["username"]}
        raise BotError("CREATION_TIMEOUT")

    def bot_token(self, bot_id: int) -> str:
        r = self.api("getManagedBotToken", user_id=bot_id)
        require(r.get("ok") and isinstance(r.get("result"), str), f"TOKEN_FETCH_{r.get('error_code')}")
        return r["result"]

    def restrict(self, bot_id: int) -> dict:
        r = self.api("setManagedBotAccessSettings", user_id=bot_id, is_access_restricted=True)
        require(r.get("ok") is True, f"ACCESS_SET_{r.get('error_code')}")
        access = self.api("getManagedBotAccessSettings", user_id=bot_id)
        require(access.get("ok") and access["result"].get("is_access_restricted") is True, "ACCESS_NOT_RESTRICTED")
        require(not access["result"].get("added_users"), "ACCESS_HAS_EXTRA_USERS")
        return {"is_access_restricted": True, "added_users": 0}

    def get_me(self, token: str) -> dict:
        r = self.call(token, "getMe", {})
        return {"ok": True, "id": r["result"]["id"], "username": r["result"]["username"]} if r.get("ok") else {"ok": False, "error_code": r.get("error_code")}

    # Commands.
    def provision(self, host: str, username: str, name: str, timeout: int, announce=print) -> dict:
        title = item_name(host)
        link = creation_link(username, name)
        self.item_absent(title)
        announce(json.dumps({"step": "confirm-in-telegram", "link": link}), flush=True)
        bot = self.await_creation(username, timeout)
        token = self.bot_token(bot["id"])
        me = self.get_me(token)
        require(me.get("ok") and me["id"] == bot["id"], "TOKEN_DOES_NOT_MATCH_BOT")
        access = self.restrict(bot["id"])
        item_id = self.store(title, token, bot, host)
        return {"outcome": "verified", "host": host, "bot": bot, "access": access,
                "item": {"vault": VAULT, "title": title, "id": item_id, "field": "credential"}}

    def status(self, bot_id: int) -> dict:
        r = self.api("getManagedBotToken", user_id=bot_id)
        if not r.get("ok"):
            return {"managed": False, "error_code": r.get("error_code")}
        access = self.api("getManagedBotAccessSettings", user_id=bot_id)
        return {"managed": True, "getMe": self.get_me(r["result"]),
                "access": {"is_access_restricted": access["result"].get("is_access_restricted"),
                           "added_users": len(access["result"].get("added_users") or [])} if access.get("ok") else access.get("error_code")}

    def neutralize(self, bot_id: int) -> dict:
        """Revoke the current token; the replacement is discarded, so nobody holds a working token."""
        old = self.bot_token(bot_id)
        r = self.api("replaceManagedBotToken", user_id=bot_id)
        require(r.get("ok") and isinstance(r.get("result"), str) and r["result"] != old, f"REPLACE_{r.get('error_code')}")
        self.sleep(3)
        old_me = self.get_me(old)
        require(not old_me["ok"], "OLD_TOKEN_STILL_VALID")
        return {"outcome": "verified", "bot_id": bot_id, "old_token_getMe": old_me["error_code"],
                "note": "Delete the bot in @BotFather (https://t.me/BotFather?start=deletebot) and retire its 1Password item."}


def write_receipt(name: str, data: dict) -> Path:
    RECEIPTS.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = RECEIPTS / f"{name}.json"
    path.write_text(json.dumps({**data, "at": time.strftime("%Y-%m-%dT%H:%M:%S%z")}, indent=1) + "\n")
    path.chmod(0o600)
    return path


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = p.add_subparsers(dest="cmd", required=True)
    link = sub.add_parser("link", help="print the one-tap creation link")
    link.add_argument("--username", required=True)
    link.add_argument("--name", required=True)
    prov = sub.add_parser("provision", help="create, restrict and store a host bot")
    prov.add_argument("--host", required=True)
    prov.add_argument("--username", required=True)
    prov.add_argument("--name", required=True)
    prov.add_argument("--timeout", type=int, default=900)
    prov.add_argument("--reconcile", action="store_true", help="resume a creation already confirmed by the owner")
    resume = sub.add_parser("resume", help="finish provisioning for a bot already confirmed by its owner")
    resume.add_argument("--host", required=True)
    resume.add_argument("--username", required=True)
    resume.add_argument("--bot-id", type=int, required=True)
    for cmd in ("status", "neutralize"):
        sub.add_parser(cmd).add_argument("--bot-id", type=int, required=True)
    args = p.parse_args(argv)
    fleet = Fleet()
    try:
        if args.cmd == "link":
            result = {"link": creation_link(args.username, args.name)}
        elif args.cmd == "provision":
            if args.reconcile:
                title = item_name(args.host)
                fleet.item_absent(title)
                bot = fleet.await_creation(args.username, args.timeout)
                token = fleet.bot_token(bot["id"])
                me = fleet.get_me(token)
                require(me.get("ok") and me["id"] == bot["id"], "TOKEN_DOES_NOT_MATCH_BOT")
                access = fleet.restrict(bot["id"])
                item_id = fleet.store(title, token, bot, args.host)
                result = {"outcome": "verified", "host": args.host, "bot": bot, "access": access,
                          "item": {"vault": VAULT, "title": title, "id": item_id, "field": "credential"}}
            else:
                result = fleet.provision(args.host, args.username, args.name, args.timeout)
            write_receipt(args.host, result)
        elif args.cmd == "resume":
            title = item_name(args.host)
            require(bool(USERNAME_RE.match(args.username)), "INVALID_USERNAME")
            fleet.item_absent(title)
            bot = {"id": args.bot_id, "username": args.username}
            token = fleet.bot_token(bot["id"])
            me = fleet.get_me(token)
            require(me.get("ok") and me["id"] == bot["id"] and me["username"].lower() == args.username.lower(), "TOKEN_DOES_NOT_MATCH_BOT")
            access = fleet.restrict(bot["id"])
            item_id = fleet.store(title, token, bot, args.host)
            result = {"outcome": "verified", "host": args.host, "bot": bot, "access": access,
                      "item": {"vault": VAULT, "title": title, "id": item_id, "field": "credential"}}
            write_receipt(args.host, result)
        elif args.cmd == "status":
            result = fleet.status(args.bot_id)
        else:
            result = fleet.neutralize(args.bot_id)
            write_receipt(f"neutralize-{args.bot_id}", result)
    except BotError as e:
        print(json.dumps({"outcome": "refused", "error": e.code, **({"detail": e.detail} if e.detail else {})}))
        return 1
    print(json.dumps(result))
    return 0


if __name__ == "__main__":
    sys.exit(main())
