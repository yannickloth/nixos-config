#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
#
# Provision Unsloth Studio accounts and LiteLLM connections.
#
# There are two halves in this one file:
#
#   host mode (default)  Runs as nicky on the host, reads the agenix-decrypted
#                        password file and the shared LiteLLM master key, then
#                        sends them over stdin to a process inside the Studio
#                        container.
#   --inner              Runs inside the container with Studio's own Python
#                        environment and calls its official account/provider
#                        storage functions. It never patches Studio code and
#                        never writes a table or encrypted secret by hand.
#
# Exit code 10 means state changed and the container must be restarted so
# Studio reloads its in-process account policy cache.

import argparse
import hashlib
import json
import os
import sqlite3
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

CONTAINER_PYTHON = "/opt/unsloth-studio/unsloth_studio/bin/python"
CONTAINER_SCRIPT = "/run/unsloth-studio-provision.py"
CONTAINER_STUDIO_HOME = "/opt/unsloth-studio"
CONTAINER_BACKEND = "/opt/unsloth-studio/src/studio/backend"


def load_master_key(cfg):
    home = Path(os.environ.get("HOME", str(Path.home())))
    runtime = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    candidates = [
        home / ".config" / "opencode" / "keys.json",
        Path(runtime) / "agenix" / "opencode-keys.env",
        Path("/etc/secrets/opencode-keys.env"),
    ]
    want_urls = set(cfg.get("master_key_urls", []))
    for path in candidates:
        try:
            text = path.read_text(encoding="utf-8")
        except OSError:
            continue
        try:
            if path.name == "keys.json":
                data = json.loads(text)
            else:
                _, _, payload = text.partition("=")
                data = json.loads(payload.strip())
        except Exception:
            continue
        if isinstance(data, dict):
            for key in ("LITELLM_MASTER_KEY", "litellm-proxy"):
                value = data.get(key)
                if isinstance(value, str) and value:
                    return value
            for url in want_urls:
                value = data.get(url)
                if isinstance(value, str) and value:
                    return value
    key_file = home / ".config" / "opencode" / "keys" / "litellm-proxy.key"
    try:
        value = key_file.read_text(encoding="utf-8").strip()
        if value:
            return value
    except OSError:
        pass
    return None


def read_password_file(path):
    values = {}
    try:
        text = Path(path).read_text(encoding="utf-8")
    except OSError as exc:
        raise SystemExit(f"unsloth-studio-provision: cannot read {path}: {exc}")
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip().lower()
        value = value.strip()
        if key and value:
            values[key] = value
    return values


def host_main(args):
    cfg = json.loads(Path(args.config).read_text(encoding="utf-8"))
    runtime = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    password_file = args.password_file or f"{runtime}/agenix/unsloth-studio-passwords"
    try:
        values = read_password_file(password_file)
    except SystemExit as exc:
        print(str(exc), file=sys.stderr)
        return 1

    accounts = []
    missing_passwords = []
    for account in cfg.get("accounts", []):
        user = str(account.get("password_user", account["username"])).lower()
        base = values.get(user)
        if not base or base == "CHANGE_ME":
            missing_passwords.append(user)
            continue
        password = base + base if account.get("double_password") else base
        accounts.append(
            {
                "username": account["username"],
                "role": account.get("role", "user"),
                "login_alias": account.get("login_alias"),
                "password": password,
            }
        )
    if not accounts:
        print(
            "unsloth-studio-provision: no filled password entries in "
            f"{password_file}; skipping account passwords, provisioning connections only",
            file=sys.stderr,
        )
    elif missing_passwords:
        print(
            "unsloth-studio-provision: no filled password for "
            + ", ".join(missing_passwords)
            + "; those accounts are skipped",
            file=sys.stderr,
        )

    master_key = load_master_key(cfg)
    if master_key is None:
        print(
            "unsloth-studio-provision: LiteLLM master key not found; "
            "connections will be created without a saved key",
            file=sys.stderr,
        )
    payload = {
        "accounts": accounts,
        "connections": cfg.get("connections", []),
        "master_key": master_key,
    }
    cmd = [
        args.podman,
        "exec",
        "-i",
        args.container,
        CONTAINER_PYTHON,
        CONTAINER_SCRIPT,
        "--inner",
        "--wait",
        str(args.wait),
    ]
    try:
        proc = subprocess.run(
            cmd,
            input=json.dumps(payload).encode("utf-8"),
            timeout=max(30, args.wait + 60),
        )
        return proc.returncode
    except subprocess.TimeoutExpired:
        print("unsloth-studio-provision: container provisioning timed out", file=sys.stderr)
        return 1
    except OSError as exc:
        print(f"unsloth-studio-provision: cannot run podman exec: {exc}", file=sys.stderr)
        return 1


def inner_wait_for_owner(seconds):
    auth_db = os.path.join(
        os.environ.get("UNSLOTH_STUDIO_HOME", CONTAINER_STUDIO_HOME),
        "auth",
        "auth.db",
    )
    deadline = time.monotonic() + max(0, seconds)
    while True:
        if os.path.isfile(auth_db):
            try:
                uri = f"file:{auth_db}?mode=ro"
                conn = sqlite3.connect(uri, uri=True, timeout=2.0)
                try:
                    row = conn.execute(
                        "SELECT 1 FROM auth_user WHERE username = 'unsloth'"
                    ).fetchone()
                finally:
                    conn.close()
                if row is not None:
                    return True
            except sqlite3.Error:
                pass
        if time.monotonic() >= deadline:
            return False
        time.sleep(1.0)


def fetch_models(base_url, api_key, timeout=2.0):
    if not api_key or not base_url:
        return None
    req = urllib.request.Request(
        base_url.rstrip("/") + "/models",
        headers={"Authorization": f"Bearer {api_key}"},
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            data = json.loads(resp.read().decode("utf-8"))
    except Exception:
        return None
    items = data.get("data") if isinstance(data, dict) else None
    if not isinstance(items, list):
        return None
    return sorted(
        {
            str(item.get("id"))
            for item in items
            if isinstance(item, dict) and isinstance(item.get("id"), str) and item.get("id")
        }
    )


def inner_main(args):
    os.environ.setdefault("UNSLOTH_STUDIO_HOME", CONTAINER_STUDIO_HOME)
    backend = os.environ.get("UNSLOTH_PROVISION_BACKEND", CONTAINER_BACKEND)
    sys.path.insert(0, backend)

    if args.wait and not inner_wait_for_owner(args.wait):
        print(
            "unsloth-studio-provision: Studio auth database did not initialize; skipping",
            file=sys.stderr,
        )
        return 0
    try:
        payload = json.loads(sys.stdin.read())
    except Exception as exc:
        print(f"unsloth-studio-provision: invalid payload: {exc}", file=sys.stderr)
        return 1

    from auth import policy as auth_policy
    from auth import storage as auth_storage
    from auth.hashing import verify_password
    from storage import credential_secrets, providers_db
    from utils.account_context import OWNER, run_as
    from utils.managed_provider_url_settings import (
        get_managed_private_provider_urls_allowed,
        set_managed_private_provider_urls_allowed,
    )

    changed = False

    # Owner account: set the requested password and login alias first, because
    # Studio refuses to create managed accounts while the owner still has the
    # bootstrap password. With an unfilled password file there is nothing to
    # set for passwords, but existing accounts still get their connections.
    owner = next(
        (a for a in payload.get("accounts", []) if a.get("role") == "owner"), None
    )
    if owner is not None and owner.get("password"):
        record = auth_storage.get_user_and_secret("unsloth")
        want_owner_update = (
            record is None
            or record[3]
            or not verify_password(owner["password"], record[0], record[1])
        )
        if want_owner_update:
            auth_storage.update_password(
                "unsloth", owner["password"], revoke_refresh_tokens=True
            )
            changed = True
    if owner is not None:
        alias = owner.get("login_alias")
        if alias:
            accounts = auth_storage.list_accounts()
            owner_row = next(
                (a for a in accounts if a.get("username") == "unsloth"), None
            )
            if owner_row is None or owner_row.get("login_alias") != alias:
                auth_storage.set_owner_login_alias(alias)
                changed = True

    # Managed accounts.
    for account in payload.get("accounts", []):
        username = str(account["username"]).lower()
        if account.get("role") == "owner" or not account.get("password"):
            continue
        password = account["password"]
        record = auth_storage.get_user_record(username)
        needs_update = True
        if record is not None and record.get("role") != "owner":
            if (
                int(record.get("is_active") or 0) == 1
                and int(record.get("must_change_password") or 0) == 0
                and verify_password(
                    password, record["password_salt"], record["password_hash"]
                )
            ):
                needs_update = False
        if not needs_update:
            continue
        if record is None:
            setup = auth_storage.issue_account_setup_code(username=username)
        else:
            account_id = record["account_id"]
            if int(record.get("is_active") or 0) != 1:
                auth_storage.set_account_active(account_id, True)
            setup = auth_storage.issue_account_setup_code(account_id=account_id)
        login = auth_storage.authenticate_account_login(username, setup["setup_code"])
        if login is None:
            raise RuntimeError(f"setup code refused for {username}")
        updated = auth_storage.update_account_password(
            username,
            password,
            expect_password_hash=login[1],
            expect_secret=login[2],
        )
        if updated is None:
            raise RuntimeError(f"password update refused for {username}")
        changed = True

    # Managed accounts must be allowed to use LAN/loopback provider URLs.
    if not get_managed_private_provider_urls_allowed():
        set_managed_private_provider_urls_allowed(True)
        changed = True

    master_key = payload.get("master_key")
    model_cache = {}
    connections = payload.get("connections", [])

    def apply_for(account):
        nonlocal changed

        for connection in connections:
            provider_id = hashlib.sha256(
                ("unsloth-studio-litellm-" + str(connection["key"])).encode("utf-8")
            ).hexdigest()[:16]
            base_url = str(connection["base_url"])
            if base_url not in model_cache:
                model_cache[base_url] = fetch_models(base_url, master_key)
            models = model_cache[base_url]
            existing = providers_db.get_own_provider(provider_id)
            effective_models = (
                models
                if models is not None
                else (list(existing.get("models") or []) if existing else [])
            )
            if existing is None:
                providers_db.create_provider(
                    id=provider_id,
                    provider_type="custom",
                    display_name=str(connection["display_name"]),
                    base_url=base_url,
                    models=effective_models,
                    available_models=effective_models,
                    api_type="chat_completions",
                    shared=False,
                )
                changed = True
            else:
                updates = {}
                if existing.get("display_name") != connection["display_name"]:
                    updates["display_name"] = str(connection["display_name"])
                if existing.get("base_url") != base_url:
                    updates["base_url"] = base_url
                if not existing.get("is_enabled"):
                    updates["is_enabled"] = True
                if existing.get("api_type", "chat_completions") != "chat_completions":
                    updates["api_type"] = "chat_completions"
                if existing.get("models") != effective_models:
                    updates["models"] = effective_models
                if existing.get("available_models") != effective_models:
                    updates["available_models"] = effective_models
                if existing.get("shared"):
                    updates["shared"] = False
                if updates:
                    providers_db.update_provider(provider_id, **updates)
                    changed = True
            if master_key:
                saved = credential_secrets.get_provider_api_key(provider_id)
                if saved != master_key:
                    credential_secrets.save_provider_api_key(provider_id, master_key)
                    changed = True

    # Apply connections to every active account, including accounts that were
    # already created before this provisioning run (and while the password
    # file still has placeholders).
    for row in auth_storage.list_accounts():
        if not row.get("is_active", True):
            continue
        account = {"username": row["username"], "role": row.get("role", "user")}
        if account["role"] == "owner":
            context = OWNER
        else:
            context = auth_storage.get_account(str(account["username"]).lower())
            if context is None:
                continue
        run_as(context, apply_for, account)

    auth_policy.invalidate_account_cache()
    print(
        "unsloth-studio-provision: "
        + ("updated Studio accounts/connections" if changed else "already up to date")
    )
    return 10 if changed else 0


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--inner", action="store_true")
    parser.add_argument("--wait", type=int, default=120)
    parser.add_argument("--config")
    parser.add_argument("--password-file")
    parser.add_argument("--podman", default="podman")
    parser.add_argument("--container", default="unsloth-studio")
    args = parser.parse_args()
    if args.inner:
        return inner_main(args)
    if not args.config:
        parser.error("--config is required in host mode")
    return host_main(args)


if __name__ == "__main__":
    raise SystemExit(main())
