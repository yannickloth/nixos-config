# AGENTS.md

This file provides guidance to LLM Harnesses like Claude Code (claude.ai/code) or opencode (opencode.ai) when working with code in 
this repository.

## Commands

### System Management
- **Update packages**: `nix flake update` (updates flake.lock)
- **Apply configuration**: `sudo nixos-rebuild switch --flake ./`
- **Format Nix files**: `nix fmt` (repo formatter is `pkgs.nixfmt`, `flake.nix:97`;
  `nixfmt-rfc-style` is a deprecated alias for the same package)
- **Check syntax**: Use `nixd` language server for Nix files

### Build and Test
- **Test configuration**: `sudo nixos-rebuild test --flake ./` (applies without making it default)
- **Build configuration**: `sudo nixos-rebuild build --flake ./` (builds without switching)

## Architecture

This is a modular NixOS configuration using Nix flakes with the following structure:

### Core Architecture
- **Flake-based**: Uses `flake.nix` as entry point with nixpkgs-unstable and home-manager
- **Multi-host support**: Configurations for five hosts — three laptops (laptop-hera, laptop-p16, laptop-xps), one desktop (desktop-leto), and one server (server-nike)
- **Modular design**: Separates concerns into roles, apps, services, users, and hardware-specific modules

### Directory Structure
- `hosts/`: Host-specific configurations and hardware configurations
- `users/`: User account definitions and home-manager configurations
- `roles/`: Common base configuration applied to all systems (nix, fonts, fhs-compat, shell, i18n, system, nix-gc)
- `apps/`: Application/tooling installs (android, java, typst, wine, etc.)
- `services/`: Daemon/network service configs (avahi, samba, tor, podman, etc.)
- `desktop/`: Desktop environments, window managers, display & audio (gnome, plasma, xserver, pipewire)
- `games/`: Gaming support (games, steam)
- `security/`: Security hardening (sudo, tpm, yubikey)
- `hardware/`: Hardware-specific modules (Intel CPU/graphics, printers, bluetooth, pcscd, etc.)
- `packages/`: Custom package definitions (in-tree pins and wrappers: aptos, opencode, orca, strata, unsloth-studio, hermes-agent, craft-apps) plus small build helpers used by modules (`packages/printing`, `packages/postgresql`)
- `environments/`: Environment-specific configurations (laptop, laptop-firewall, family-laptop shared module set)

### Key Configuration Patterns
- **Feature modules**: Each module under `apps/`, `services/`, `desktop/`, `games/`, `security/` enables specific functionality
- **Conditional groups**: User groups are conditionally added based on enabled services
- **Hardware abstraction**: Hardware-specific config separated from host logic
- **Home Manager integration**: User configurations managed via home-manager modules
- **Generated JSON files**: Write user-facing JSON with `(import ../lib).jsonFile { ... }`, not `builtins.toJSON`. `builtins.toJSON` emits the whole document on one line; `jsonFile` renders the same document indented, so `~/.config/opencode/opencode.json`, `~/.pi/agent/models.json` and `~/.config/strata/run.json` stay readable and diffable. `lib.jsonArg` stays one-line on purpose (it is a command argument).

### Host Configuration Flow
1. `flake.nix` defines nixosConfigurations for each host
2. Host configuration imports base modules, user configs, and hardware configs
3. Feature modules are selectively imported to enable features
4. Hardware modules provide device-specific settings

### Secrets Management
- Secrets are managed with [agenix](https://github.com/ryantm/agenix): age-encrypted
  `.age` files committed to git, recipients declared in `secrets.nix` — see
  `secrets-structure/README.md` for the key-store and re-keying model
- Password hashes live in `.nix` files; non-secret config is excluded from the repo
- CIFS credentials stored per mount in `secrets/cifs/<name>.secrets` (gitignored)

### External Dependencies
- **nixos-hardware**: Hardware-specific configurations from NixOS/nixos-hardware
- **home-manager**: User environment and dotfile management
- **Binary caches**: Uses cache.nixos.org with experimental features enabled

## Software configuration

Applies to any third-party software config — NixOS/home-manager modules, config files (litellm, …), systemd units, env files, containers — whether new, modified, or being debugged. Full workflow: the `configure-software` skill (`.opencode/skills/configure-software`).

Non-negotiables, even if the skill is not loaded:

- **Establish reality before changing.** Which machine is the target, what it actually runs (NixOS of this flake, NixOS of another flake, or non-NixOS + standalone home-manager), what serves the running instance (which file, flake and lock, profile, or unit), and its live state (unit status, journal, ports, on-disk artifacts). A config in this repo may apply to nothing on the machine the user means — e.g. laptop-p16 runs CachyOS + standalone home-manager, not the NixOS configuration in `hosts/laptop-p16/`.
- **Verify hypotheses before writing.** Every option, flag, or capability claim (name, type, meaning, version applicability) must be checked against the pinned version's authoritative source: the pinned nixpkgs/home-manager source for Nix options, vendor docs + the installed package for config files and capabilities. Comments in the repo are user text and are never evidence. Eval errors and service crashes are backstops, not the discovery loop.
- **Fix tasks: read the journal before the config.**
- **Scope the change to the intended delivery path** and prove the other paths are untouched (one software often reaches several machines via different paths: NixOS hosts, standalone home-manager, containers).
- **Validate before claiming done:** linters + `nix flake check` + build of the affected host(s); on the local target: apply, live-test every path the config claims, clean up stale leftovers; commit with the root cause, not just the diff. For non-trivial changes, have `software-config-auditor` (`.opencode/agents/`) verify the options pre- and post-write.
- **Before running state-changing commands:** validate parameters and predict consequences — the `validate-command` skill (`.opencode/skills/validate-command`).
- The auditor gate needs a primary agent permitted to launch subagents; if it is not permitted, self-verify per the skill's triviality rule and report that the independent audit was skipped.
- **The audit loop runs to convergence, not to a verdict.** Keep round → fix → round going until **two consecutive rounds return zero findings at every severity**; a PASS that carries findings is a fix round, not a clean round. Report each round's number, verdict and severity spread. Full rules: `configure-software` skill §3.6.
- **Fix the fact, not the finding**: before committing a fix, grep every site that encodes the fact (`--include=*.nix --include=*.md --include=*.sh`) and check each. **Brief the auditor blind** in every round after the first: goal, constraints, diff, pins, limits, and your claims *as claims to refute* — no findings list, no fix rationales, no conclusions handed as evidence — with mandated design attack, state enumeration, site closure, execute-the-gate, a rotated persona, and "what it could not check".

## Development Notes
- All systems use `nixpkgs.config.allowUnfree = true`
- Nix flakes and nix-command experimental features are enabled
- Store optimization and garbage collection are configured
- Systems use mutable users disabled by default for security