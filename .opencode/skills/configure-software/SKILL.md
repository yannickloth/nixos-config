---
name: Configure Software
description: Use when adding, enabling, changing, or debugging configuration for third-party software in this repo — NixOS/home-manager modules, config files (e.g. litellm), systemd units, env files, containers — on any host, new or existing config.
---

# Configure Software

Configuring third-party software in this fleet: NixOS/home-manager modules,
config files, systemd units, env files, containers. Hosts (flake.nix):
laptop-hera, laptop-p16, laptop-xps, desktop-leto, server-nike.

**Core principle — verify hypotheses upfront, not trial-and-error.** Before any
edit, every option, flag, or capability you intend to use is a *hypothesis*
(name, type, meaning, version applicability) that must be checked against the
authoritative source of the **pinned** version. Eval/build errors and service
crashes are backstops, not the discovery loop: if one surfaces a wrong option,
the process failed.

## Errors this skill prevents

| Error | Prevention step |
|---|---|
| Trusting a stale in-repo comment about software behaviour | Phase 1: capability claims → vendor docs + installed store path |
| Assuming runtime state from the config (service up/down, env file present) | Phase 0.3: unit status, journal, ports, cat the on-disk artifacts |
| Configuring the wrong path (NixOS module vs standalone HM vs container) | Phase 0.4: delivery-path map + serving chain |
| Writing an option that does not exist in the pinned version | Phase 1.4: pre-write hypothesis check |
| Fixing only the broken path | Phase 3.4: live-test every path the config claims |
| Stale artifacts of the broken state survive the fix | Phase 3.5: leftover cleanup + re-verify |
| A change silently breaks the other delivery path | Phase 3.2: other-path integrity |
| Committing a config that was never applied/tested | Phase 3: apply → test → commit with root cause |

## Roles

- **Main agent — thin orchestrator, not empty.** Owns the state (target,
  reality, ledger), makes decisions, talks to the user, and is the **sole
  writer**. Runs quick live checks (systemctl, journalctl, curl, grep) and
  one-shot validation commands directly.
- **`software-config-auditor` subagent** — the heavy read-only verification:
  fresh context, re-derives from sources, does not trust the writer's ledger.
  Two modes: *hypothesis-check* (pre-write) and *audit* (post-write).
- **Triviality threshold:** single option, known software, version unchanged →
  the main agent self-verifies (one grep in the pinned source), no subagent.
  Anything heavier → auditor.
- Any state-changing command the phases below trigger (apply, perturbation,
  cleanup) goes through the `validate-command` skill first.

## Phase 0 — Establish reality (before touching anything)

### 0.1 Task type
- **Build** (new or extended config): check vendor docs/source *before*
  reading the in-repo config, so the repo's claims don't steer the
  investigation.
- **Fix** (something misbehaves): read the **journal before the config**.
- If the target state is underspecified ("set up litellm"), ask first: which
  providers/models/auth/ports, and on which host.

### 0.2 Host state — where the agent is, what the target runs
```sh
hostname                      # in this fleet the hostname IS the flake host name
test -d /etc/nixos && echo NIXOS || echo NOT-NIXOS
head -3 /etc/os-release
nixos-rebuild list-generations | head -3  # current generation (NixOS only; nixos-rebuild-ng has no plain "list")
ls ~/.config/home-manager     # standalone home-manager? Its flake.lock has its OWN pins
```
| Target state | Consequences |
|---|---|
| NixOS, managed by **this** flake, current generation | Standard chain, full local validation |
| NixOS, but another/older flake or stale generation | Flag the divergence before editing |
| Non-NixOS + standalone home-manager (e.g. laptop-p16 = CachyOS) | The repo's NixOS modules don't apply here. The same files may be served by the standalone flake — `~/.config/home-manager/home.nix` is a **symlink into this repo**: same file, *different lock/pins*. Determine what actually serves the software there |
| Off-system dev box | Static verification only |

### 0.3 Service runtime state (if the software runs or should run)
```sh
systemctl --user status <unit>        # or --system; note the restart count
journalctl --user -u <unit> -n 50 --no-pager
ss -tlnp | grep <port>
systemctl --user cat <unit>           # Unit + Service sections
# then cat the on-disk artifacts the unit references:
# EnvironmentFile=/Environment= targets, /run, /tmp, /var/lib
```
"Config writes X" ≠ "X is on disk". Stale env files and build artifacts outlive
config edits and keep influencing the running process.

### 0.4 Delivery-path map + serving chain
List **every** path by which this software reaches a running instance:
- which hosts import its module (grep the repo),
- which machines run a standalone-home-manager variant (check symlinks/copies
  in `~/.config/home-manager/`),
- containers.

Then state the **serving chain** of the *target* instance: exactly which file,
flake, lock, profile, and unit feed it. One file can be delivered by different
flakes with different pins. Worked example — litellm: `services/litellm-proxy.nix`
is a NixOS module imported by server-nike (active) and laptop-p16 (inert while
it runs CachyOS); `packages/litellm-proxy/home.nix` is a user-service module
imported by `users/nicky/nicky-hm.nix`, enabled only `isP16 && isCachyOS`, and
served on p16 by the standalone flake in `~/.config/home-manager/` (own lock).
Three paths, one software, different pins per path.

### 0.5 Version pinning — per path
See `references/nixpkgs-source.md`. Record the pinned version for *each* path
that matters; paths can pin different versions — say so.

### 0.6 Authoritative source per surface

| Config surface | Authoritative source |
|---|---|
| NixOS/home-manager option | the **pinned nixpkgs/home-manager source on disk** (option definition + docstring) — not nixos.org (tracks another revision) |
| Config file (yaml/json/toml) | vendor docs **at the pinned version**; published schema if any |
| CLI flags | `--help`/man **of the pinned store binary** |
| systemd unit | `systemd.unit(5)` |
| env vars / .env | vendor docs at the pinned version |
| container | image docs; `podman inspect` of the running container |

Presence and absence checks go through `find`/`rg` against the pinned
source — never a directory eyeball (modules hide in category subdirs:
litellm's upstream module is `nixos/modules/services/misc/litellm.nix`,
defining `services.litellm.{enable,package,stateDir,host,port,settings,
environment,environmentFile,openFirewall}`). The repo's
`services.litellm-proxy` (system) and `litellm-proxy` (home-manager) are
separate in-tree surfaces layered on the package — check the upstream
module's option set and yaml schema before inventing raw-config options.

## Phase 1 — Verify hypotheses

### 1.1 Claim classes
- **Option claims** (Nix options, config-file keys, CLI flags): name, type,
  meaning, version applicability → sources per 0.6.
- **Capability claims** (what the software supports: backends, fallbacks,
  bundled binaries): vendor docs **and the installed store path** — grep the
  package for the claimed feature, check schema/manifest files, check that
  claimed binaries exist in the package. A config comment saying "falls back to
  SQLite" is a claim, not evidence.

### 1.2 Repo comments are never evidence
Comments in this repo are user-written and rot. They may record *why*, never
*what the software does*.

### 1.3 Live perturbation (fix tasks)
If the root-cause hypothesis is cheaply testable at runtime, run the smallest
reversible experiment **before** writing config (e.g. `rm <stale-env-file> &&
systemctl --user restart <unit>`). Only on the target machine, only what a
"fix it" request implies, and per the `validate-command` skill.

### 1.4 Gate — pre-write check
Non-trivial change → launch `software-config-auditor` (hypothesis-check mode)
with: software, pinned version + source paths, target host + state, serving
chain, and the intended option/claim set with your stated meanings.
**No option is written that failed the check.** Failed/absent option → adapt
(correct name/shape) or escalate to the user (bump version? overlay? different
module?). Source unreachable → mark UNVERIFIED and stop; never guess from
memory. If the auditor cannot be launched (the parent agent lacks `subagent`
permission), self-verify the full claim set per the triviality rule instead
and state in the report that the independent check was skipped.

## Phase 2 — Write

### Case A — from scratch
Minimal config; only verified options. Environment conventions:
- Nix: generated JSON via `(import ../lib).jsonFile` (not `builtins.toJSON`);
  secrets via agenix only (`secrets/<name>.age` + `age.secrets.<name>`);
  placement: `services/` / `apps/` / `hosts/<host>/` following neighbours.
- systemd: user vs system unit; `EnvironmentFile=` targets must exist (or be
  created by a preceding unit).
- config files: the vendor's canonical example for the feature, adapted — not
  remembered.

### Case B — existing config
1. Read the whole block first; note which hosts/users it applies to.
2. Check whether the software's version moved since it was written
   (`git log` on the file, `nix flake update` history). If it did, re-verify the
   **entire** block, not just the touched options.
3. Minimal diff; preserve hand-tuned values; don't "clean up" options not
   documented as deprecated.
4. Scope to the intended delivery path(s) — see 3.2.

## Phase 3 — Validate against reality

### 3.1 Static
- changed Nix files: `nix fmt -- --check <files>` (then `nix fmt <files>`),
  `statix lint`, `deadnix` (from the repo devShell — direnv activates it;
  otherwise `nix develop -c statix lint`);
- repo: `nix flake check`;
- affected host(s): `nix build .#nixosConfigurations.<host>`;
- other surfaces: `systemd-analyze verify`, schema check, the software's own
  check/validate mode where it has one.

### 3.2 Other-path integrity
`git diff --stat`: only intended files? If shared code changed, build/eval the
other affected hosts too. Report each other path: intentionally changed /
untouched.

### 3.3 Apply
- Target == agent's host and the request implies deploy/fix → apply
  (`home-manager switch --flake ...` / `sudo nixos-rebuild switch --flake ./`),
  after the `validate-command` skill's checks.
- Remote target → don't apply; hand the user the exact command list for that
  host and mark runtime unverified.

### 3.4 Live-test every path the config claims
Every model/endpoint/feature the config claims — not just the one that was
broken. Curl the endpoints, watch the journal, confirm restart counts stop
growing.

### 3.5 Stale-leftover cleanup
Remove artifacts of the old/broken state that nothing manages anymore (env
files, state dirs, drop-ins). Then re-verify health (3.4) — the cleanup
itself can break things.

### 3.6 Re-verify + audit → **converge**
Re-run 3.4. Non-trivial → `software-config-auditor` (audit mode) with the diff,
the reality claims, and your ledger. On FAIL: present the findings to the user
before proceeding.

**Convergence is the stopping condition, not one round.** Keep the
round → fix → round loop running until **two consecutive rounds return zero
findings at every severity** (an auditor's "what I could not check" section is
not a finding; an unverified claim is not a pass). Do not stop after a PASS that
carries findings — a PASS-with-findings is a fix round, not a clean round. Say
each round's number, verdict and severity spread to the user, every round.

Three rules that make the rounds converge instead of spinning (all three are
failures measured in the 2026-12 desktop-leto `/data` change: 9 rounds, highs in
rounds 7, 8 and 9):

1. **Fix the fact, not the finding.** A finding names one file; the fact it
   encodes usually lives in more. Before committing a fix, grep the whole repo
   for every site that carries the fact and check each one:
   `grep -rn "<the fact's literal text|paths|host list>" --include=*.nix
   --include=*.md --include=*.sh .`. The `/data` change produced three rounds of
   the same class: the restore-order fix reached plan + `verify.sh` and left the
   third site in `prepare.sh`; `/steamlib` was stated fleet-wide in three files
   six "doc sweeps" apart; "Studio on every host" survived a round that fixed two
   of its four sites.
2. **Brief the auditor blind.** The auditor is independent; the *brief* is
   yours, and a brief written by the tainted author taints the review. In every
   round after the first, hand over: the goal, the constraints, the diff range,
   the pins, the tool limits, and your live-state claims **as claims to refute**.
   Do not hand over a findings list, your fix rationales, your conclusions
   ("here is the evidence chain, verify it" is priming), or your audit-round
   narrative. Mandate, every round: design attack (propose the strongest
   alternative layout, name this design's failure modes), state enumeration
   (mount × applied × cluster-location × service-running × boot-entry, and for
   each state whether the repo's own text predicts the outcome), site closure
   (rule 1, run by the auditor too), execute-the-gate (run the real commands,
   derive the verdicts), and "what I could not check and why". Rotate the persona
   per round: operator-in-this-state, sysadmin-from-six-months-later, lazy
   implementer whose checks pass on nothing, disk failure, security.
3. **Run your own gate code against reality before writing it.** Every check you
   add, execute the exact command and read the output (read-only substitutes
   where a verb is denied: `strings` on the binary, `busctl get-property` for a
   denied `systemctl`). Three of the round 7-9 findings were checks that passed on
   nothing: `grep 'PATH.*steam'` against a lowercase `path`, `is-active` on a
   `Type=oneshot`, and `! grep '/data ' /etc/fstab | grep -q …` (vacuous when the
   line is absent). Also build the toplevel and grep `/activate` in the **first**
   pass, not in round 4: eval-clean configs produce activation-time failures
   (`chown root:postgres` against a group the config no longer creates).

### 3.7 Commit + report
Commit message (root cause, not just the diff):
```
fix(<area>): <what changed>

<why it was broken — root cause>
<what the software actually supports>
<what the other delivery paths do — untouched or intentionally changed>
<tradeoff, if any>
```
Final report to the user:
- **reality line:** agent on X (runs …) · target Y (runs …) · served by Z
  (file/flake/lock/unit)
- **ledger:** per option/claim → hypothesis → source (store path + file +
  line, or URL + version anchor) → confirmed/adjusted/invalidated
- live-test results, other-path status, what remains unverified.

## References
- `references/nixpkgs-source.md` — pinned source paths, versions, option greps,
  snapshot updates.
- `references/nix-gotchas.md` — Nix module mechanics that fail silently.
