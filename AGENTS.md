# AGENTS.md

This file provides guidance to LLM Harnesses like Claude Code (claude.ai/code) or opencode (opencode.ai) when working with code in 
this repository.

## Commands

### System Management
- **Update packages**: `nix flake update` (updates flake.lock)
- **Apply configuration**: `sudo nixos-rebuild switch --flake ./`
- **Format Nix files**: `nix fmt <files>` to format. Check canonicality with `nixfmt -c <files>`
  (the repo formatter, `flake.nix:110`: exit 0 canonical, exit 1 prints "not formatted"), or
  with `nix fmt -- --check <files>`, which measures the same on the pinned formatter -
  exit 1 + "<file>: not formatted" on a non-canonical file, exit 0 silent on a canonical
  one, file left unchanged. The `--` is what lets `--check` reach nixfmt as its option;
  `nix fmt --check <file>` (no `--`) is `error: unrecognised flag '--check'`; `nix fmt --
  --check` with no file arguments reads stdin with a deprecation warning; passing a
  directory prints "Passing directories or non-Nix files ... is deprecated" and then checks
  the `.nix` files inside it (exit 1 if any is non-canonical) - so **never pass `.`**.
  Two measurement rules this bullet's first version cost: capture the exit status of the
  *command*, never of the pipe that displays it; and prove the fixture is non-canonical
  (`nixfmt - < in > out; cmp in out`) before concluding that a check does or does not work.
  (Full rule incl. the "never pass `.`" rule and why:
  `~/code/llm-harness-plugins/configure-software/skills/configure-software/references/nix-gotchas.md` item 6)
- **Check citations**: the three pins are **required** (without them the citations naming
  pinned sources cannot be judged, so the check exits 2 instead of reporting false
  offences): `PIN_NIXPKGS=<nixpkgs source> PIN_STC=<switch-to-configuration-ng source>
  PIN_AGENIX=<agenix source> sh scripts/citation-check.sh`. Every numeric citation must
  point at lines that exist in a file its name denotes (a tracked repo file, or a file of
  the pinned nixpkgs / activation-program / agenix sources); CI runs it as
  `checks.citations` with all three pins from the flake. It checks **length, not meaning**
  - its Known-limits block says what it cannot see, and `sh scripts/citation-content-probe.sh file:LINE[-END]`
  prints the cited lines for review. Historical line numbers are prose, never `file.nix:NNN`.
- **Check syntax / lint**: `statix check` (exit 1 on warnings - repo-wide it is clean only file-by-file; scope the claim to the files you touched), `deadnix .`
  (exits 0 even when it reports dead code);
  static eval: `nix flake check --no-build` (plain `check` also builds every
  `checks.*` — see the `configure-software` skill, 3.1). (`nil`/`nixd` are
  editor language servers — OpenCode does not run LSPs, so they are not an
  agent check step.)

### Build and Test
- **Test configuration**: `sudo nixos-rebuild test --flake ./` (applies without making it default)
- **Build configuration**: `sudo nixos-rebuild build --flake ./` (builds without switching)
- **Run the gate alone**: `nix flake check` needs the whole box (~27-45 min here: 5 host
  configs plus 40 checks). Run it next to another heavy nix job and both die - measured on
  this host: `kernel: Out of memory: Killed process 437094 (nix) total-vm:21704756kB`, with
  the gate log ending mid-`hosts-eval`.

## Architecture

This is a modular NixOS configuration using Nix flakes with the following structure:

### Core Architecture
- **Flake-based**: Uses `flake.nix` as entry point with the three channels — `nixpkgs` (nixos-26.05), `nixpkgs-unstable`, and `home-manager` (release-26.05); the repo calls these the *pins* (`~/code/llm-harness-plugins/configure-software/skills/configure-software/references/nixpkgs-source.md`, "The three channels"). nixpkgs-unstable also supplies the laptop-p16 kernel (`linux_zen`, `flake.nix:751-755`). `users/flake.nix` is a second flake with its own pins.
- **Multi-host support**: Configurations for five hosts — three laptops (laptop-hera, laptop-p16, laptop-xps), one desktop (desktop-leto), and one server (server-nike)
- **Modular design**: Separates concerns into roles, apps, services, users, and hardware-specific modules

### Directory Structure
- `hosts/`: Host-specific configurations and hardware configurations
- `users/`: User account definitions and home-manager configurations
- `roles/`: Common base configuration applied to all systems (`base`, nix, fonts, fhs-compat, shell, i18n, system, nix-gc, …)
- `apps/`: Application/tooling installs (android, java, typst, wine, etc.)
- `services/`: Daemon/network service configs (avahi, samba, tor, podman, etc.)
- `desktop/`: Desktop environments, window managers, display & audio (gnome, plasma, xserver, pipewire)
- `games/`: Gaming support (games, steam)
- `security/`: Security hardening (sudo, tpm, yubikey)
- `hardware/`: Hardware-specific modules (Intel CPU/graphics, printers, bluetooth, pcscd, etc.)
- `packages/`: Custom package definitions (in-tree pins and wrappers: aptos, `opencode2` (attr `opencode`), orca, strata, unsloth-studio, hermes-agent, craft-apps) plus small build helpers used by modules (`packages/printing`, `packages/postgresql`)
- `environments/`: Environment-specific configurations (laptop, laptop-firewall, family-host shared module set, …)
- `overlays/`: Channel overlays (`ai-unstable.nix` — the packages swapped to nixpkgs-unstable)
- `lib/`: Repo helpers (`jsonFile`, `jsonArg`, `aclStamp`)
- `tests/`: namaka snapshot checks (`tests/snapshots/`) plus the flake's unit checks
- `secrets-structure/`: agenix key-store and re-keying model (`README.md`)

### Key Configuration Patterns
- **Conditional groups**: User groups are conditionally added based on enabled services
- **Hardware abstraction**: Hardware-specific config separated from host logic
- **Home Manager integration**: User configurations managed via home-manager modules
- **Generated JSON files**: Write user-facing JSON with `(import ../lib).jsonFile { ... }`, not `builtins.toJSON`. Mechanics and rationale: `~/code/llm-harness-plugins/configure-software/skills/configure-software/references/nix-gotchas.md` item 4.

### Host Configuration Flow
1. `flake.nix` defines nixosConfigurations for each host
2. Host configuration imports base modules, user configs, and hardware configs
3. Roles, apps, services, and user modules are imported per host from the `hosts/` configuration
4. Hardware modules provide device-specific settings

### Secrets Management
- Secrets are managed with [agenix](https://github.com/ryantm/agenix): age-encrypted
  `.age` files committed to git, recipients declared in `secrets.nix` — see
  `secrets-structure/README.md` for the key-store and re-keying model
- Login password hashes are agenix secrets at `secrets/passwords/<user>.hash.age`
  (`users/passwords.nix`, consumed as `hashedPasswordFile`) — never inline in `.nix`
- Plaintext secret files are gitignored; the encrypted `.age` forms are committed
- CIFS credentials follow the pattern `secrets/cifs/<name>.secrets.age` →
  decrypted at `/etc/nixos/cifs/<name>.secrets` (dir gitignored; consumer
  `services/cifs-nestor.nix`, whose agenix mapping is commented out and whose
  host import is not active yet)

### External Dependencies
- **nixos-hardware**: Hardware-specific configurations from NixOS/nixos-hardware
- **home-manager**: User environment and dotfile management
- **Binary caches**: `cache.nixos.org` plus the fleet's own nix-serve peer caches
  (desktop-leto on the LAN, laptop-xps/laptop-hera over Tailscale; laptop-p16 is
  in repair and its substituter/signing key are commented out until it returns,
  `roles/nix.nix:73-80`, per-host signing keys at `roles/nix.nix:85-93`),
  `fallback = true` so an unreachable peer never aborts a build; experimental
  features enabled (`nix-command`, `flakes`). The CachyOS (lantian) and cachix
  substituter lines there are commented out.

## Software configuration

Applies to any third-party software config — NixOS/home-manager modules, config files (litellm, …), systemd units, env files, containers — whether new, modified, or being debugged. Full workflow: the `configure-software` skill (registered by the `configure-software` plugin, `~/code/llm-harness-plugins/configure-software`).

Non-negotiables, even if the skill is not loaded:

- **Establish reality before changing** (skill 0.1-0.6). Which machine is the target, what it actually runs (NixOS of this flake, NixOS of another flake, or non-NixOS + standalone home-manager), what serves the running instance (which file, flake and lock, profile, or unit), and its live state (unit status, journal, ports, on-disk artifacts). A config in this repo may apply to nothing on the machine the user means — e.g. laptop-p16 runs CachyOS + standalone home-manager, not the NixOS configuration in `hosts/laptop-p16/`.
- **Verify hypotheses before writing** (skill 1.1-1.2, source map 0.6). Every option, flag, or capability claim (name, type, meaning, version applicability) must be checked against the pinned version's authoritative source: the pinned nixpkgs/home-manager source for Nix options, vendor docs + the installed package for config files and capabilities. Comments in the repo are user text and are never evidence. Eval errors and service crashes are backstops, not the discovery loop.
- **Settle deterministically what can be settled** (skill, core principle). Where a check can run that settles a claim — test, linter, schema, dry-run, exit code, hash — run it and record the command + its output, never a paraphrase. Model interpretation (the auditor included) is for what cannot be checked.
- **Fix tasks: read the journal before the config** (skill 0.1).
- **Scope the change to the intended delivery path** (skill 0.4, 3.2) and prove the other paths are untouched (one software often reaches several machines via different paths: NixOS hosts, standalone home-manager, containers).
- **Validate before claiming done** (skill 3.1-3.7): linters + `nix flake check` + build of the affected host(s); on the local target: apply, live-test every path the config claims, clean up stale leftovers; commit with the root cause, not just the diff. Use `software-config-auditor` (registered by the same plugin) only when the change **adds or re-derives** an option, flag or version claim that no deterministic check settles. When an eval, build, `--help`, schema check or live request decides the question, run that instead — a data update whose correctness such a check decides does not get an audit.
- **Before running state-changing commands:** validate parameters and predict consequences — the `validate-command` skill (registered by the same plugin).
- The auditor gate needs a primary agent permitted to launch subagents; if it is not permitted, self-verify the **whole claim set** against the pinned source (the triviality rule's self-verify path, at full scope) and report that the independent audit was skipped.
- **When an audit is warranted, the loop runs to convergence, not to a verdict.** Keep round → fix → round going until **two consecutive rounds return zero findings at every severity**; a PASS that carries findings is a fix round, not a clean round. Report each round's number, verdict and severity spread. (Repo-level: the skill's §3.6 "re-verify + audit" now carries all three too - added in the plugin worktree; its commit/push is the outstanding piece.)
- **Fix the fact, not the finding.** A finding names one file; the fact it encodes usually lives in more. Before committing a fix, grep every site that encodes it (`--include=*.nix --include=*.md --include=*.sh`) and check each. (Repo-level, as above.)
- **Brief the auditor blind** in every round after the first: hand over the goal, the constraints, the diff range, the pins, the tool limits, and your live-state claims **as claims to refute** — no findings list, no fix rationales, no conclusions handed as evidence. Mandate every round: design attack, state enumeration, site closure, execute-the-gate, a rotated persona, and "what I could not check". (Repo-level, as above.)

## Development Notes
- All systems use `nixpkgs.config.allowUnfree = true`
- GC: `roles/nix-gc.nix`; store optimization (`nix.settings.auto-optimise-store`): `roles/base.nix`
- Systems use mutable users disabled by default for security