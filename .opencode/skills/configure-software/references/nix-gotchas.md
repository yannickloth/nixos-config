# Nix gotchas in this repo

The Nix-specific instantiation of "verify hypotheses". Each entry is a
silent-failure class — check the relevant one before writing.

1. **Assignment priority: plain < `mkDefault` < `mkForce`.** When overriding a
   value another module set, check how the original was declared. Canonical
   example in this repo: the `TimeoutStartSec = mkForce "15m"` block in
   flake.nix (comment: home-manager defines the unit with plain priority, so
   plain assignment would lose).
2. **Setting vs defining an option.** `services.foo.bar = …` must reference an
   option *defined* by a module in scope. Adding a new option means defining
   it — `options.foo = lib.mkOption { type = …; default = …; description = …; }`
   in your module — not merely assigning to it. ("The option … does not exist"
   is the eval backstop; verify in the pinned source first.)
3. **`lib.mkIf` for conditionals** — the repo's standard pattern: the
   home-manager module wraps its whole config in
   `config = lib.mkIf cfg.enable { … }`
   (`packages/litellm-proxy/home.nix`, the `mkIf cfg.enable` block — grep by
   content, line refs drift).
4. **Generated JSON: `(import ../lib).jsonFile { … }`**, never
   `builtins.toJSON` in a generated file — one-liner output destroys diffs and
   readability (AGENTS.md, Key Configuration Patterns). `lib.jsonArg` stays
   one-line on purpose (it is a command argument).
5. **Secrets: agenix only.** `secrets/<name>.age` + `age.secrets.<name>`;
   never inline values. Creating a new secret needs the age private keys,
   which live on the key-store machine — check the agent's host can create and
   decrypt the secret it needs.
6. **Formatting: nixfmt (RFC style)** — the flake's formatter.
   `nix fmt -- --check <changed files>` (exit 1 when unformatted); format
   changed files only — the repo is not yet fully reformatted, don't
   bulk-reformat.
7. **User vs system units.** home-manager: `systemd.user.services.<name>` (or
   the newer `home.services.<name>`); NixOS: `systemd.services.<name>`.
   Different option trees, different state locations. The litellm case: the
   same software ships as a system service (NixOS hosts) and a user service
   (standalone home-manager) — a fix to one is not automatically a fix to the
   other.
8. **`import` vs `callPackage` for derivation sets** — see the comment in
   flake.nix (`packages.${system}`): `callPackage` wraps with
   `makeOverridable` and leaks `override`/`overrideDerivation` attrs into
   consumers (it once leaked into `home.packages`).
