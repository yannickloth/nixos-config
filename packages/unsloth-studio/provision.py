#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
#
# Provision Unsloth Studio accounts and LiteLLM connections.
#
# Host mode reads the exported NixOS password hashes (exported by
# services/unsloth-studio-passwords.nix on NixOS, or the CachyOS installer
# helper on laptop-p16) and the shared LiteLLM master key, then sends them over
# stdin to a process inside the Studio container.
#
# Inner mode writes the NixOS hash markers into auth.db and uses Studio's own
# Python storage functions for the provider connections.
# Exit code 10 means state changed and the container must be restarted.

import argparse
import hashlib
import io
import json
import os
import secrets
import sqlite3
import subprocess
import sys
import time
import urllib.request
import uuid
from datetime import datetime, timezone
from pathlib import Path

CONTAINER_PYTHON = "/opt/unsloth-studio/unsloth_studio/bin/python"
CONTAINER_SCRIPT = "/run/unsloth-studio-provision.py"
CONTAINER_STUDIO_HOME = "/opt/unsloth-studio"
CONTAINER_BACKEND = "/opt/unsloth-studio/src/studio/backend"
PASSWORD_USERS = ("nicky", "aeiuno", "sven", "aaron")


def iso_now():
    return datetime.now(timezone.utc).isoformat()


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


def read_hashes(path):
    values = {}
    try:
        text = Path(path).read_text(encoding="utf-8")
    except OSError:
        return values
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip().lower()
        value = value.strip()
        if key and value.startswith("$"):
            values[key] = value
    return values


def host_main(args):
    cfg = json.loads(Path(args.config).read_text(encoding="utf-8"))
    accounts = []
    if not args.refresh:
        runtime = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
        password_file = cfg.get("password_file") or f"{runtime}/agenix/unsloth-studio-password-hashes"
        users = [str(a.get("password_user", a["username"])).lower() for a in cfg.get("accounts", [])]
        hashes = {}
        deadline = time.monotonic() + 15.0
        while True:
            hashes = read_hashes(password_file)
            missing = [user for user in users if not hashes.get(user)]
            if not missing or time.monotonic() >= deadline:
                break
            time.sleep(0.5)
        if missing:
            print(
                "unsloth-studio-provision: missing NixOS password hash for "
                + ", ".join(sorted(set(missing)))
                + f" in {password_file}",
                file=sys.stderr,
            )

        for account in cfg.get("accounts", []):
            user = str(account.get("password_user", account["username"])).lower()
            crypt_hash = hashes.get(user)
            if not crypt_hash:
                continue
            accounts.append(
                {
                    "username": account["username"],
                    "role": account.get("role", "user"),
                    "login_alias": account.get("login_alias"),
                    "double_password": bool(account.get("double_password")),
                    "crypt_hash": crypt_hash,
                }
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
                conn = sqlite3.connect(f"file:{auth_db}?mode=ro", uri=True, timeout=2.0)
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


def password_marker(crypt_hash, double):
    return ("nixos-double:" if double else "nixos:") + crypt_hash


def apply_auth_hashes(auth_storage, accounts):
    changed = False
    conn = auth_storage.get_connection()
    try:
        for account in accounts:
            username = str(account["username"]).casefold()
            role = str(account.get("role", "user"))
            marker = password_marker(account["crypt_hash"], bool(account.get("double_password")))
            row = conn.execute(
                "SELECT * FROM auth_user WHERE username = ?", (username,)
            ).fetchone()
            with conn:
                if username == "unsloth" and role == "owner":
                    if row is None:
                        jwt_secret = secrets.token_urlsafe(64)
                        conn.execute(
                            """
                            INSERT INTO auth_user (
                                username, password_salt, password_hash, jwt_secret,
                                must_change_password, account_id, role, is_active,
                                created_at, setup_code_hash, setup_code_expires_at,
                                account_password_salt, account_password_hash,
                                account_jwt_secret, model_allowlist, login_alias
                            ) VALUES (?, 'nixos-crypt', ?, ?, 0, 'owner', 'owner', 1, ?,
                                      NULL, NULL, NULL, NULL, NULL, NULL, ?)
                            """,
                            (
                                username,
                                marker,
                                jwt_secret,
                                iso_now(),
                                account.get("login_alias"),
                            ),
                        )
                        changed = True
                    else:
                        updates = {}
                        if row["password_hash"] != marker:
                            updates["password_salt"] = "nixos-crypt"
                            updates["password_hash"] = marker
                            updates["jwt_secret"] = secrets.token_urlsafe(64)
                            updates["must_change_password"] = 0
                            updates["setup_code_hash"] = None
                            updates["setup_code_expires_at"] = None
                            conn.execute(
                                "DELETE FROM refresh_tokens WHERE username = ?", (username,)
                            )
                        elif row["must_change_password"] != 0:
                            updates["must_change_password"] = 0
                        alias = account.get("login_alias")
                        if alias is not None and row["login_alias"] != alias:
                            updates["login_alias"] = alias
                        if updates:
                            cols = ", ".join(f"{k} = ?" for k in updates)
                            conn.execute(
                                f"UPDATE auth_user SET {cols} WHERE username = ?",
                                (*updates.values(), username),
                            )
                            changed = True
                    continue
                if username == "unsloth":
                    continue
                if row is None:
                    account_id = uuid.uuid4().hex
                    legacy_salt = secrets.token_hex(16)
                    legacy_secret = secrets.token_urlsafe(64)
                    conn.execute(
                        """
                        INSERT INTO auth_user (
                            username, password_salt, password_hash, jwt_secret,
                            must_change_password, account_id, role, is_active,
                            created_at, setup_code_hash, setup_code_expires_at,
                            account_password_salt, account_password_hash,
                            account_jwt_secret, model_allowlist, login_alias
                        ) VALUES (?, ?, 'managed-account', ?, 0, ?, 'user', 1, ?,
                                  NULL, NULL, 'nixos-crypt', ?, ?, NULL, NULL)
                        """,
                        (
                            username,
                            legacy_salt,
                            legacy_secret,
                            account_id,
                            iso_now(),
                            marker,
                            secrets.token_urlsafe(64),
                        ),
                    )
                    changed = True
                else:
                    updates = {}
                    if row["account_password_hash"] != marker:
                        updates["account_password_salt"] = "nixos-crypt"
                        updates["account_password_hash"] = marker
                        updates["account_jwt_secret"] = secrets.token_urlsafe(64)
                        updates["must_change_password"] = 0
                        updates["setup_code_hash"] = None
                        updates["setup_code_expires_at"] = None
                        conn.execute(
                            "DELETE FROM refresh_tokens WHERE username = ?", (username,)
                        )
                    elif row["account_jwt_secret"] is None:
                        updates["account_jwt_secret"] = secrets.token_urlsafe(64)
                    elif row["must_change_password"] != 0:
                        updates["must_change_password"] = 0
                    if row["is_active"] != 1:
                        updates["is_active"] = 1
                    if updates:
                        cols = ", ".join(f"{k} = ?" for k in updates)
                        conn.execute(
                            f"UPDATE auth_user SET {cols} WHERE username = ?",
                            (*updates.values(), username),
                        )
                        changed = True
        # Ensure each managed account has its private workspace directory.
        for row in conn.execute(
            "SELECT account_id, role FROM auth_user WHERE role != 'owner'"
        ).fetchall():
            account_dir = Path(
                os.path.join(
                    os.environ.get("UNSLOTH_STUDIO_HOME", CONTAINER_STUDIO_HOME),
                    "accounts",
                    str(row["account_id"]),
                )
            )
            try:
                account_dir.mkdir(parents=True, exist_ok=True)
                os.chmod(account_dir, 0o700)
            except OSError:
                pass
    finally:
        conn.close()
    return changed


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
    from storage import credential_secrets, providers_db
    from utils.account_context import OWNER, run_as
    from utils.managed_provider_url_settings import (
        get_managed_private_provider_urls_allowed,
        set_managed_private_provider_urls_allowed,
    )

    changed = apply_auth_hashes(auth_storage, payload.get("accounts", []))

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


def native_main(args):
    """Apply connections to the native (non-container) Studio in $HOME/.unsloth/studio."""
    home = Path(os.environ.get("HOME", str(Path.home())))
    studio_home = Path(args.studio_home) if args.studio_home else home / ".unsloth" / "studio"
    if not studio_home.is_dir():
        print("unsloth-studio-provision: native Studio not installed", file=sys.stderr)
        return 1
    backends = sorted(
        studio_home.glob("unsloth_studio/lib/python*/site-packages/studio/backend")
    )
    if not backends:
        print("unsloth-studio-provision: native Studio backend not found", file=sys.stderr)
        return 1
    os.environ["UNSLOTH_STUDIO_HOME"] = str(studio_home)
    os.environ["UNSLOTH_PROVISION_BACKEND"] = str(backends[-1])

    cfg = json.loads(Path(args.config).read_text(encoding="utf-8"))
    master_key = load_master_key(cfg)
    if master_key is None:
        print(
            "unsloth-studio-provision: LiteLLM master key not found",
            file=sys.stderr,
        )
        return 1
    payload = {
        "accounts": [],
        "connections": cfg.get("connections", []),
        "master_key": master_key,
    }
    # The backend creates studio.db and the default owner while it boots;
    # wait for both here so a failed bootstrap is an error (the activation
    # must not mark the connection as provisioned).
    studio_db = studio_home / "studio.db"
    auth_db = studio_home / "auth" / "auth.db"
    deadline = time.monotonic() + max(0, args.wait)
    owner_ready = False
    while True:
        if studio_db.is_file() and auth_db.is_file():
            try:
                conn = sqlite3.connect(f"file:{auth_db}?mode=ro", uri=True, timeout=2.0)
                try:
                    row = conn.execute(
                        "SELECT 1 FROM auth_user WHERE username = 'unsloth'"
                    ).fetchone()
                finally:
                    conn.close()
                if row is not None:
                    owner_ready = True
            except sqlite3.Error:
                pass
        if owner_ready:
            break
        if time.monotonic() >= deadline:
            print(
                "unsloth-studio-provision: native Studio database did not initialize",
                file=sys.stderr,
            )
            return 1
        time.sleep(0.5)

    inner_args = argparse.Namespace(**vars(args))
    inner_args.wait = 0
    saved_stdin = sys.stdin
    sys.stdin = io.StringIO(json.dumps(payload))
    try:
        rc = inner_main(inner_args)
    finally:
        sys.stdin = saved_stdin
    out_rc = 0 if rc == 10 else rc
    if out_rc != 0:
        return out_rc
    # The connection is only "fully configured" when the proxy answered its
    # model list; otherwise retry (the activation leaves the marker unwritten).
    for connection in payload["connections"]:
        models = fetch_models(str(connection["base_url"]), master_key)
        if not models:
            print(
                "unsloth-studio-provision: could not fetch models from "
                + str(connection["base_url"]),
                file=sys.stderr,
            )
            if not args.refresh:
                return 1
    return 0


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--inner", action="store_true")
    parser.add_argument("--native", action="store_true")
    parser.add_argument("--studio-home")
    parser.add_argument(
        "--refresh",
        action="store_true",
        help="refresh the LiteLLM connection model lists without touching accounts",
    )
    parser.add_argument("--wait", type=int, default=120)
    parser.add_argument("--config")
    parser.add_argument("--podman", default="podman")
    parser.add_argument("--container", default="unsloth-studio")
    args = parser.parse_args()
    if args.inner:
        return inner_main(args)
    if args.native:
        if not args.config:
            parser.error("--config is required in native mode")
        return native_main(args)
    if not args.config:
        parser.error("--config is required in host mode")
    return host_main(args)


if __name__ == "__main__":
    raise SystemExit(main())
