# SPDX-License-Identifier: AGPL-3.0-only
# Copyright 2026-present the Unsloth AI Inc. team. All rights reserved. See /studio/LICENSE.AGPL-3.0

"""Password hashing utilities for Nix-managed Unsloth Studio accounts.

Upstream Studio hashes passwords with PBKDF2-HMAC-SHA256. The NixOS login
passwords live only as SHA-512 crypt hashes (secrets/passwords/<user>.hash.age)
and cannot be converted to PBKDF2. This override keeps PBKDF2 for passwords
set from inside Studio, and verifies the marker prefixes below with libcrypt:

    nixos:$6$...          verify password against the NixOS SHA-512 crypt hash
    nixos-double:$6$...   the user types the NixOS password twice; verify the
                          first half against the NixOS SHA-512 crypt hash

The file is bind-mounted read-only into the Studio container by
packages/unsloth-studio/container.nix.
"""

import ctypes
import hashlib
import hmac
import secrets
import threading
from typing import Tuple

_NIXOS_PREFIX = "nixos:"
_NIXOS_DOUBLE_PREFIX = "nixos-double:"

_crypt_lock = threading.Lock()
_crypt_lib = None
_crypt_fn = None


def _load_crypt():
    global _crypt_lib, _crypt_fn
    if _crypt_fn is not None:
        return _crypt_fn
    for name in ("libcrypt.so.1", "libcrypt.so"):
        try:
            lib = ctypes.CDLL(name)
            fn = lib.crypt
            fn.argtypes = [ctypes.c_char_p, ctypes.c_char_p]
            fn.restype = ctypes.c_char_p
            _crypt_lib = lib
            _crypt_fn = fn
            return fn
        except (OSError, AttributeError):
            continue
    raise RuntimeError("libcrypt is not available in the Studio container")


def _crypt_matches(password: str, crypt_hash: str) -> bool:
    if not password or not crypt_hash or "\x00" in password or "\x00" in crypt_hash:
        return False
    try:
        fn = _load_crypt()
    except RuntimeError:
        return False
    with _crypt_lock:
        result = fn(password.encode("utf-8"), crypt_hash.encode("utf-8"))
    if not result:
        return False
    try:
        produced = result.decode("utf-8")
    except UnicodeDecodeError:
        return False
    return hmac.compare_digest(produced, crypt_hash)


def hash_password(password: str, salt: str | None = None) -> Tuple[str, str]:
    """Hash a password using PBKDF2-HMAC-SHA256. Returns (salt, hex_hash) tuple."""
    if salt is None:
        salt = secrets.token_hex(16)
    dk = hashlib.pbkdf2_hmac(
        "sha256",
        password.encode("utf-8"),
        salt.encode("utf-8"),
        100_000,
    )
    return salt, dk.hex()


def verify_password(password: str, salt: str, hashed: str) -> bool:
    """Verify against a NixOS crypt hash, a doubled NixOS hash, or upstream PBKDF2."""
    if hashed.startswith(_NIXOS_DOUBLE_PREFIX):
        crypt_hash = hashed[len(_NIXOS_DOUBLE_PREFIX) :]
        if len(password) < 2 or len(password) % 2 != 0:
            return False
        half = password[: len(password) // 2]
        if half + half != password:
            return False
        return _crypt_matches(half, crypt_hash)
    if hashed.startswith(_NIXOS_PREFIX):
        return _crypt_matches(password, hashed[len(_NIXOS_PREFIX) :])

    dk = hashlib.pbkdf2_hmac(
        "sha256",
        password.encode("utf-8"),
        salt.encode("utf-8"),
        100_000,
    )
    return hmac.compare_digest(dk.hex(), hashed)


_EQUALIZE_SALT = "0" * 32
_EQUALIZE_HASH = "0" * 64


def equalize_login_work(password: str) -> None:
    """Spend the verification cost with no stored hash, so a miss is not faster to reject."""
    verify_password(password, _EQUALIZE_SALT, _EQUALIZE_HASH)
