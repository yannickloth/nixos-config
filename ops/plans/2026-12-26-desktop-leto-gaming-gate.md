# desktop-leto: Unsloth Studio gaming gate (stop on Steam/games, notify why)

- **Date:** 2026-12-26
- **Status:** plan only — nothing in this plan is wired yet. The Steam user scope
  (trigger) exists (`packages/steam-scoped`, used only by
  `hosts/desktop-leto/desktop-leto.nix`). No Studio service, no gate script, no
  Desktop wrapper change is applied.
- **Scope:** `desktop-leto` only. Its four accounts all enable the native
  Unsloth Studio backend: nicky `:8888`, aeiuno `:18888`, sven `:28888`,
  aaron `:38888` (`users/nicky/nicky-hm.nix:215`, `users/aeiuno/aeiuno-hm.nix:82-88`,
  `users/kid-hm.nix:60-66`). No other host changes.
- **Already done (separate from this plan):** LiteLLM fallback
  `04-l-sergeant: [08-l-warrant-officer]` in `services/litellm-proxy.nix` and
  `packages/litellm-proxy/home.nix`, with `docs/ai-ranks.md` and
  `docs/litellm-proxy-design.md` updated. That covers remote use through
  `opencode` while this gate makes Studio unavailable on desktop-leto.
- **Evidence note:** the `systemd-run`/`systemctl` statements marked
  *(measured)* were tested on this host with systemd 260; the upstream
  Unsloth Desktop statements were read from `unslothai/unsloth`
  `studio/src-tauri` (HEAD, Cargo version 2026.4.8; the packaged Desktop is
  0.1.941-beta, so re-check the marked items on desktop-leto during rollout).
  Also verified: `ConditionPathExists=!%t/...` works in a user unit file
  (present → `ConditionResult=no`, absent → `yes`); `gamemoded -s` prints
  `gamemode is inactive`; GameMode runs custom scripts via `/bin/sh -c`;
  `tauri-plugin-autostart` uses `auto_launch` with `current_exe`; `notify-send`
  accepts `-h string:NAME:VALUE`.

---

## 1. Why unloading is not enough

Known Studio behavior (read from upstream `studio/src-tauri` and from the
repo's measured Desktop notes for the packaged 0.1.941-beta):

1. **Studio reloads a local model on the next request.** Unloading the model
   frees VRAM only until the next request names a local model; the backend then
   starts `llama-server` again and takes the GPU back.
2. **A relaunched Desktop starts its own backend.** Desktop preflight probes
   for a ready backend. With none, it sees `ManagedReady` and spawns its own
   owned backend (which it starts and stops itself). That backend has the same
   reload behavior.
3. **An attached external backend survives Desktop exit.** Desktop's exit
   cleanup calls `stop_backend`, which stops only an owned backend
   (`stop_backend_inner`). A backend started by a systemd user unit is external
   (ownerless): Desktop attaches with `AttachedReady` and leaves it alone on
   exit (`use-tauri-backend.ts` handles `attached_ready` without starting a
   backend; `cleanup_child_processes` calls `stop_backend`; no owned handle →
   nothing stopped). That is why the backend must be its own unit, and why the
   gate must stop the Desktop scope and the backend unit separately.
4. **Desktop cannot work with no backend at all.** Tauri bundles the UI
   assets, but every API call — models, chats and the provisioned LiteLLM
   connection — goes to the local Studio backend. Stopping the backend makes
   Desktop unable to reach remote models too. This is accepted: while gaming,
   remote LLM use goes through `opencode`/`pi` → LiteLLM proxy, not Desktop.
   The notification says so.
5. **Desktop quit is a clean SIGTERM exit on Linux.** The quit-confirmation
   path is macOS-only (`#[cfg(target_os = "macos")] quit_requires_confirmation`);
   on Unix a signal runs `setup_unix_termination_signals` → cleanup. No dialog
   should block the stop (verify on desktop-leto; 25 s stop timeout + kill
   fallback if it does).

Therefore, on gaming start the gate must:

- quit Unsloth Desktop (the Tauri app);
- stop the Studio backend unit (which also stops any Studio-spawned
  `llama-server` in the unit's cgroup and closes the HTTP port);
- refuse to start Desktop again until the gaming trigger is gone.

And on gaming end:

- start the Studio backend unit again if Studio was active before gaming
  (unit active, or Desktop running, or the Studio port listening);
- leave Desktop closed (the user opens it when wished);
- notify what happened and why.

## 2. Notifications: what the user sees and why

Yes, a notification is possible in every place the gate acts. Use
`${pkgs.libnotify}/bin/notify-send` (the same tool `games/games.nix` uses in
GameMode's start/end hooks). `systemctl --user show-environment` carries
`DBUS_SESSION_BUS_ADDRESS` on a Plasma systemd session (measured on this host);
still, if `notify-send` fails, write the message to stderr/journal and never
block the gate.

Common options: `-a "Unsloth gaming gate"` (application name),
`-h string:x-canonical-private-synchronous:unsloth-gaming-gate` (asks the
notification server to replace the previous gate notification; where the server
ignores the hint, notifications stack normally), icon from the Unsloth icon if
available (else `dialog-information`/`dialog-warning`/`dialog-error`).

"Studio was active before gaming" means any of: `unsloth-studio-backend.service`
active, `unsloth-desktop.scope` active, or the user's Studio port listening.

| Event | Urgency | Summary | Body |
|---|---|---|---|
| Steam/game starts; Studio was active | normal | `Unsloth Studio paused for gaming` | `Steam or a game is using the GPU. The local Studio backend was stopped and restarts automatically when Steam and all games exit.` |
| Steam/game starts; Studio was not active | normal | `Unsloth Studio paused for gaming` | `Steam or a game is using the GPU. The Studio backend was not running before gaming and stays stopped; open Unsloth Desktop after gaming to start it.` |
| Desktop was running and the gate stopped it | low | `Unsloth Desktop closed for gaming` | `Unsloth Desktop was closed so the game gets the GPU and memory.` (sent after the "paused" notification) |
| User tries to open Desktop while gaming | normal | `Unsloth Desktop is unavailable during gaming` | `Unsloth Desktop cannot start while Steam or a game is running (GPU reserved for gaming). It becomes available when Steam and all games exit.` |
| Gaming ends; backend restarted | normal | `Unsloth Studio backend restarted` | `Steam and all games exited. The Studio backend is running again; open Unsloth Desktop to use it.` |
| Gaming ends; Studio was not active before | low | `Gaming ended` | `Unsloth Studio was not running before gaming and stays stopped. Open Unsloth Desktop to start it.` |
| Backend stop failed | critical | `Could not stop Unsloth Studio for gaming` | `The Studio backend is still running. The game may be slower or run out of video memory. Stop it manually: systemctl --user stop unsloth-studio-backend.service` |
| Backend restart failed | critical | `Unsloth Studio did not restart after gaming` | `Start it manually: systemctl --user start unsloth-studio-backend.service` |

The "why stopped / restartable" state is also readable without a notification:

- `unsloth-gaming-gate status` prints the gate state: paused triggers, Desktop
  and backend unit states, whether the backend will restart on gaming end, and
  the last gate action.
- `systemctl --user status unsloth-studio-backend.service` shows the unit
  stopped; the notifications also land in the user journal.

## 3. Components

### 3.1 Native Studio backend unit (`unsloth-studio-backend.service`)

New option on the Studio module (native backend only), for example
`unsloth-studio.gamingGate.enable` (boolean, default `false`; set `true` for
every Studio-enabled account on desktop-leto). A `config.assertions` entry
requires `unsloth-studio.backend == "native"` when the option is enabled, so it
cannot be turned on for the container hosts by accident. When enabled, the
module writes:

- `systemd.user.services.unsloth-studio-backend`:
  - `ExecStart` runs `<homeDirectory>/.local/bin/unsloth studio --api-only -H
    127.0.0.1 -p <cfg.port>` (the home path baked at build time, as the
    container unit does with `${home}`; systemd does not expand `$HOME` in
    `ExecStart`) through the same NixOS wrapper/env as the activation DB-init
    step: `LD_LIBRARY_PATH` = `unslothRuntimeLibs` (already exported by the
    `cliWrapper`, kept as unit `Environment` for clarity), `PATH` =
    `${nodejs_24}/bin:/run/current-system/sw/bin` (the activation step's node
    path), `HOME` normal.
  - `Slice = "ai.slice"` (yields CPU/memory to the desktop, like the container
    unit and `packages/ai-slice.nix`), `Nice = 10`,
    `IOSchedulingClass = "best-effort"`, `IOSchedulingPriority = 7`.
    **`packages/ai-slice.nix` defines `ai.slice` only when `strata.enable` or
    the Studio *container* backend is on**, so the native unit needs the slice
    created too: extend that condition with
    `unsloth-studio.gamingGate.enable` (leto only; other native hosts stay
    unchanged), otherwise `Slice=ai.slice` names a unit that does not exist.
  - `KillMode = "control-group"`, `Restart = "on-failure"`,
    `RestartSec = "5s"`, `TimeoutStartSec = "120s"`,
    `TimeoutStopSec = "25s"` (backend shutdown must not hang Steam launch).
  - `Unit.ConditionPathExists = "!%t/unsloth-gaming-gate/paused"` (a `[Unit]`
    directive, not `[Service]`) so a systemd restart (or a manual start)
    during gaming cannot bring the backend back while the gate is paused. The
    gate removes the `paused` file before it starts the unit on gaming end.
  - `WantedBy = [ "default.target" ]` so the backend is up after login and
    Desktop attaches to it with `AttachedReady`. By design no model is loaded
    at startup (only a request names a local model), so the running unit holds
    no GPU by itself; verify with `nvidia-smi` in the rollout that a freshly
    started backend holds no VRAM.
- A per-user `home.file` copy of the gate script (see 3.3) at
  `~/.local/bin/unsloth-gaming-gate`.
- A oneshot service `unsloth-gaming-gate-reconcile.service` and its user timer
  `unsloth-gaming-gate-reconcile.timer` (see 3.3).

Do not reuse the name `unsloth-studio.service`: that is the container backend's
unit on server-nike and laptop-p16 (`users/nicky/nicky-hm.nix:248`). The native
unit name is distinct.

The option is off on every other host, so no unit, timer or script is written
there.

### 3.2 Desktop control scope (`unsloth-desktop.scope`)

`packages/unsloth-studio/desktop.nix` builds the launcher wrapper for
`bin/unsloth-desktop`. Add an optional `gamingGate ? false` argument to that
package and extend the wrapper **only when it is true** (it resolves the gate
as `"$HOME/.local/bin/unsloth-gaming-gate"` at runtime — a home path cannot be
baked into a system-store wrapper); `packages/unsloth-studio/home.nix` passes
`gamingGate = true` only when `gamingGate.enable` is on, so laptop-xps and
laptop-hera (the other native hosts) keep their current Desktop wrapper
unchanged. With the gate set:

1. **Gaming refusal (before any launch):** if the gate is paused
   (`$HOME/.local/bin/unsloth-gaming-gate active` exits 0; skip if the script is
   not executable), show the "Unsloth Desktop is unavailable during gaming"
   notification and exit 0 (no crash dialog from the menu).
2. **Own scope:** if `systemctl --user is-active --quiet unsloth-desktop.scope`
   is true, run the real target directly (single-instance handoff: closes the
   second window and raises the first). If the scope is `loaded` but not active
   (still deactivating), wait up to 15 s for its `LoadState` to become
   `not-loaded`; if it is still loaded then, run the real target directly
   (handoff). Otherwise, if the user manager socket exists
   (`-S "$XDG_RUNTIME_DIR/systemd/private"`), run:
   `systemd-run --user --scope --quiet --collect --unit=unsloth-desktop.scope -- "$target" "$@"`;
   without a user manager socket run `"$target" "$@"` directly (the gate's
   port-kill fallback still frees the GPU).
   Use a **scope**, not a transient service: `--scope` keeps the wrapper's
   environment (measured: `VAR=x systemd-run --user --scope -- sh -c 'echo
   $VAR'` prints `x`), while a transient service does **not** inherit caller
   variables (measured: the same test through a transient service prints
   empty). The wrapper's exported `LD_LIBRARY_PATH`, `UNSLOTH_DESKTOP_PORT`,
   `LLAMA_SERVER_PATH`, `UNSLOTH_HOST_LD_LIBRARY_PATH`, display and DBus
   variables therefore reach the app. A scope can be stopped cleanly with
   `systemctl --user stop unsloth-desktop.scope` (measured: stops the processes
   and unloads the unit).
3. **Why own scope:** `systemctl --user stop unsloth-desktop.scope` is the
   clean, reliable "quit Desktop" handle. Desktop's Unix signal handler runs
   `cleanup_child_processes`, which kills any backend Desktop owns; an attached
   external backend (our backend unit) is stopped separately by the gate.
4. The wrapper may `exec systemd-run --scope …` (it then blocks while Desktop
   runs; the scope is the control handle) or wait for it; either way the
   wrapper exits when Desktop exits. `systemd-run --scope` preserves the
   caller's environment (measured).

### 3.3 Gate script (`unsloth-gaming-gate`)

A `writeShellApplication` per user (runtime inputs: `systemd`, `util-linux`,
`libnotify`, `coreutils`, `procps`, `iproute2`, `gamemode` for `gamemoded -s`).
Installed at
`~/.local/bin/unsloth-gaming-gate`. State lives in
`$XDG_RUNTIME_DIR/unsloth-gaming-gate/` under an `flock` lock:

- `paused` — present while the gate is active (this is also the unit
  `ConditionPathExists` and the Desktop refusal flag);
- `triggers/<name>` — one marker per reason the gate is active (`steam`,
  `gamemode`);
- `state` — `was_active`, `started_at`, `last_action`.

A reboot clears `$XDG_RUNTIME_DIR`, so no stale state survives it. At logout
the runtime dir is removed when the user manager stops; where linger keeps the
user manager running (the repo sets linger for nicky), `reconcile` cleans the
state when the scope is gone.

Subcommands:

- `begin <trigger>` (trigger: `steam` or `gamemode`; Steam wrappers get their
  own per-launch scope `steam-gaming-<pid>.scope`, see 3.4):
  1. Take the lock. If `paused` exists and `triggers/<trigger>` exists, return
     0 (idempotent).
  2. If `paused` does not exist (first trigger):
     - record `was_active` (backend unit active OR Desktop scope active OR the
       user's Studio port listening);
     - create `paused` before stopping anything (so the unit condition and
       Desktop refusal hold immediately);
     - notify "Unsloth Studio paused for gaming" (text per table);
     - if `unsloth-desktop.scope` is active: notify "Unsloth Desktop closed for
       gaming", then `systemctl --user stop unsloth-desktop.scope`; wait for
       inactive (max 30 s, then `systemctl --user kill --signal=SIGKILL
       unsloth-desktop.scope`);
     - `systemctl --user stop unsloth-studio-backend.service`; wait for
       inactive (max 30 s). On timeout/failure send the critical notification
       and continue (never block launching the game);
     - defense in depth for a backend Desktop owned outside its scope: if the
       user's Studio port is still listening, find the listening PID with
       `ss -ltnp` (iproute2) and send SIGTERM (then SIGKILL after 5 s); if the
       port is still open, the critical notification says so and the gate
       continues.
  3. Create `triggers/<trigger>`; write `state` (`last_action`). Release the
     lock. Always exit 0: the gate never fails the Steam launcher. Typical
     first-stop time is a few seconds; worst case `begin` holds Steam start
     for about 65 s (30 s Desktop stop + 30 s backend stop + 5 s port-kill
     grace), and the notifications explain why.
- `end <trigger>`:
  1. Take the lock. If `paused` is absent, return 0 (nothing to end; makes
     `end` idempotent). Define `steam_live` = any active scope matches
     `steam-gaming-*.scope` (`systemctl --user list-units --type=scope
     --state=active --no-legend 'steam-gaming-*.scope'` is non-empty).
     `gamemode_live`: run `gamemoded -s`. It prints `gamemode is active` or
     `gamemode is inactive` (verified; exit 0 in both cases). If it reports
     inactive → false; if it reports active → true; **if the query fails or the
     daemon is missing → fall back to `triggers/gamemode` existing** (unknown
     must not end the pause).
  2. Handle the caller's trigger:
     - `steam`, `steam_live` true: keep its marker and return (do **not**
       restart the backend while any Steam scope runs; `reconcile` finishes
       after the last one disappears);
     - `steam`, `steam_live` false: remove `triggers/steam`;
     - `gamemode`: remove `triggers/gamemode`.
  3. If `steam_live` or `gamemode_live` (a live trigger remains), keep
     `paused` and return (do not clear state).
  4. If none: if `was_active` is true, remove `paused`, run
     `systemctl --user start unsloth-studio-backend.service`, wait up to 60 s
     for `active`; notify "Unsloth Studio backend restarted" or the critical
     "did not restart" message. If `was_active` is false, remove `paused` and
     notify "Gaming ended". Clear state. Never start Desktop. Always exit 0.
- `active` (exit 0 when the gate is paused, 1 otherwise): true while `paused`
  exists. Using the marker (not a liveness computation) means a stale marker
  still blocks Desktop launch until `reconcile` or `end` clears it; this
  prevents Desktop from slipping in and spawning its own backend during a
  crash-recovery window. The gate script is generated per user with `cfg.port`
  baked in (for the port check in `was_active`).
- `status`: human-readable state (paused, triggers, live-trigger check, unit
  and scope states, `was_active`, last action).
- `reset`: manual override: remove all triggers and `paused`, and run the `end`
  cleanup (start the backend if `was_active`, ignoring the live trigger check);
  it may therefore restart the backend while a game still runs. The escape
  hatch if the automatic paths cannot clear the state.
- `reconcile`: repair stale state after a killed wrapper or crash, using:
  `steam_live` = any active `steam-gaming-*.scope`; `steam_pending` =
  `triggers/steam` exists, `steam_live` is false, and the marker is younger
  than 60 s (grace for the gap between `begin` and scope creation);
  `gamemode_live` = `gamemoded -s` reports active (query failure → fall back to
  the `triggers/gamemode` marker, as in `end`).
  - `paused` exists → **enforce the paused invariants first**: if
    `unsloth-desktop.scope` is active, stop it; if
    `unsloth-studio-backend.service` is active, stop it; if the user's Studio
    port is listening, kill the listener as in `begin`. This stops a Desktop
    that runs inside its scope (for example a Desktop "Retry" click that starts
    its own backend). A Desktop started outside the scope is not stopped by
    this; only its backend is killed through the port. The autostart check in
    §5 is what prevents such outside-scope starts.
  - `paused` exists, no live/pending trigger → remove all trigger markers and
    run the `end` cleanup (this clears a stale `gamemode` marker once
    `gamemoded -s` reports inactive).
  - `paused` exists, `steam_live` true, `triggers/steam` missing → write the
    marker (scope created outside the gate or marker lost); the same for a
    missing `triggers/gamemode` while `gamemode_live` is true.
  - With the fallback above, a dead `gamemoded` while `triggers/gamemode`
    exists keeps the pause; `reset` is the manual escape.
  - `paused` absent, a live trigger exists → run `begin` for each live trigger
    (`steam`, `gamemode`).
  - Runs from a user systemd timer every 30 s (enabled only with the gate),
    taking the same `flock` lock as `begin`/`end`, so it waits for an in-flight
    first-stop sequence instead of racing it. This closes the SIGKILL/crash
    gap: the wrapper's `trap` alone cannot cover a killed process.

### 3.4 Steam trigger integration (`packages/steam-scoped`)

Extend the desktop-leto-only Steam wrapper (already prepared):

1. **Per-launch scope name.** Each wrapper uses its own unit,
   `steam-gaming-<pid>.scope`, so a second launch never collides with a
   lingering scope (for example a Proton game that outlived the Steam client):
   its scope is separate and its `end` sees the other active scope in
   `steam_live` and keeps the pause. No handoff special case is needed; Steam's
   own single-instance logic makes a second client exit by itself.
2. Before `systemd-run --user --scope …`:
   - call `"$HOME/.local/bin/unsloth-gaming-gate" begin steam` if the script
     is executable (otherwise no-op);
   - install a `trap` for `EXIT INT TERM` so the wrapper always tries `end`.
3. Run Steam inside its scope as a **child** (no `exec`):
   `systemd-run --user --scope --quiet --collect --unit=steam-gaming-$$.scope --
   <real-steam> "$@"`; keep its exit status. `--scope` preserves the caller
   environment (measured); a plain `exec` would replace the wrapper and skip
   the `end` step.
4. After Steam's main process exits, **wait until this scope is really gone**:
   `systemd-run --scope` returns when the main process exits even if a child
   remains in the scope (measured: a background child kept
   `systemctl --user is-active` = `active` after the command returned). Poll
   `systemctl --user show --property=LoadState --value steam-gaming-$$.scope`
   until it is not `loaded` (a Proton game can outlive the Steam client in the
   same cgroup), bounded wait (for example 5 min), then run `end` anyway;
   `end` refuses to restart while any Steam scope is still live and `reconcile`
   finishes it later.
5. Exit with Steam's exit status.

Add an optional `gamingGate ? false` argument to the `steam-scoped` helper;
when true the wrapper calls `"$HOME/.local/bin/unsloth-gaming-gate"` at runtime
(default false → wrapper behaves as today). Only desktop-leto passes
`true`, so the helper stays host-agnostic and the other hosts are unchanged.

### 3.5 Non-Steam games (GameMode hooks)

`games/games.nix` already sets `programs.gamemode.settings.custom.start/end` to
`notify-send` lines for every family host. In the pinned nixpkgs,
`programs.gamemode` creates `systemd.user.services.gamemoded`, so the hooks run
as the logged-in user (with the user's `$HOME` and session bus). On
desktop-leto only, override those two leaves (`lib.mkForce` on
`programs.gamemode.settings.custom.start` and `.end` in
`hosts/desktop-leto/desktop-leto.nix`, so the shared attrset merge does not
conflict) to:

```sh
${pkgs.libnotify}/bin/notify-send 'GameMode started'
g="$HOME/.local/bin/unsloth-gaming-gate"; if [ -x "$g" ]; then "$g" begin gamemode; fi
```

and, after the `notify-send 'GameMode ended'` line, the matching end command
(the two hooks are separate shells, so `g` is set again):

```sh
g="$HOME/.local/bin/unsloth-gaming-gate"; if [ -x "$g" ]; then "$g" end gamemode; fi
```

The `if` keeps the hook's exit status 0 when the gate script is absent, for a
user without Studio. GameMode runs
custom scripts through `/bin/sh -c` (gamemode-context.c, verified online), so
the multi-line shell string works. Note the pinned nixpkgs gamemoded user unit
force-sets `PATH` to a pkexec-only link farm, so the hook must use absolute
paths (it does: `notify-send` absolute, gate path via `$HOME`, shell builtins
for `[ -x ]`/`&&`). This covers Lutris/Prism/RetroArch runs
that use `gamemoderun`; games started without GameMode have no trigger
(documented limitation; the same caveat is in the existing GameMode hooks).

## 4. Files touched (planned)

| File | Change |
|---|---|
| `packages/unsloth-studio/home.nix` | New option `gamingGate`; native unit `unsloth-studio-backend.service`; install the gate script; timer for `reconcile`. Native backend only. |
| `packages/unsloth-studio/desktop.nix` | Optional `gamingGate` argument; when set: refusal check + transient `unsloth-desktop.scope` (`systemd-run --scope`) + notify on refusal. Other hosts unchanged. |
| `packages/unsloth-studio/gaming-gate.nix` (new) | `writeShellApplication` gate script (begin/end/active/status/reset/reconcile). |
| `packages/ai-slice.nix` | Add `unsloth-studio.gamingGate.enable` to the condition that defines `ai.slice` (native unit joins the slice on leto only). |
| `packages/steam-scoped/default.nix` | Optional gate hook: begin before scope, trap, wait for scope gone, end after. Default off. |
| `hosts/desktop-leto/desktop-leto.nix` | Pass `gamingGate = true` into `steamScoped`; override GameMode custom start/end with `mkForce` to call the gate. (The per-user enable is in the user configs below.) |
| `users/nicky/nicky-hm.nix`, `users/aeiuno/aeiuno-hm.nix`, `users/kid-hm.nix` | Set `unsloth-studio.gamingGate.enable = config.commonHm.hostName == "desktop-leto";` (leto only, even though native Studio is enabled on xps/hera/leto). |
| `ops/plans/2026-12-26-desktop-leto-gaming-gate.md` | This plan. |

Not touched: `games/steam.nix` (shared), `games/games.nix` (shared hooks),
server-nike/laptop-p16/laptop-xps/laptop-hera configs, LiteLLM configs (already
updated separately).

## 5. Edge cases and rules

- **Second Steam launch while playing:** the second wrapper gets its own
  `steam-gaming-<pid>.scope`; `begin` is idempotent, Steam's single-instance
  logic exits the second client, its scope disappears, and `end` keeps the
  pause because the first scope is still active.
- **Game keeps running after Steam quits:** the game's scope stays active;
  wrapper waits for its `LoadState` to stop being `loaded` before `end`;
  `end` refuses while any Steam scope is live; reconcile completes later.
- **Studio model was loading or generating when the game starts:** the stop
  sends SIGTERM (unit `TimeoutStopSec=25s`, then kill). The in-flight request
  is lost; this is acceptable and the notification says the gate paused Studio.
- **Studio backend was manually stopped before gaming:** `was_active` is false
  (no unit, no Desktop, no port); the gate does not start it on gaming end and
  notifies that.
- **Desktop was not running:** no Desktop stop; no Desktop relaunch.
- **Desktop was running with its own owned backend (unit inactive):**
  `was_active` is true (Desktop/port check); stopping the Desktop scope kills
  the owned backend; on gaming end the gate starts the backend unit.
- **Desktop/Steam started outside the wrappers (autostart):** upstream Desktop
  writes its autostart entry via `tauri-plugin-autostart`
  (`app.autolaunch().enable()`; the crate uses `auto_launch`, which registers
  the running executable (`current_exe`), not our wrapper — a login-time launch
  would bypass the refusal and the scope). Steam
  can likewise write `~/.config/autostart/steam.desktop`. **Required rollout
  step:** inspect both files on desktop-leto after first launch; keep Desktop's
  "Launch at login" disabled on desktop-leto and either disable Steam
  autostart or replace its entry with one that calls the wrapper. Do not
  declare the rollout done until both entries are checked. (If a desktop
  autostart entry is wanted, add a home-manager-managed `.desktop` that calls
  `unsloth-desktop`, not the store app.)
- **Fast user switch:** the gate is per-user (`systemctl --user`, per-user
  port). Another logged-in user's Studio backend on the same 6 GB card is not
  stopped by this user's gate. Documented limitation; a host-level watcher is
  out of scope (would need a system service and all users' units).
- **Steam crashed/killed mid-game:** `reconcile` sees `paused` with no live
  steam trigger and runs the `end` cleanup and restarts the backend.
- **Reboot/logout during gaming:** a reboot clears `$XDG_RUNTIME_DIR` and
  units start fresh on next login (backend unit starts; Steam/Desktop start via
  their own launchers/autostart check). At logout the runtime dir is removed
  when the user manager stops; where linger keeps it running, `reconcile`
  clears the state once all `steam-gaming-*.scope` units are gone. The timer
  does not run
  while the user manager is stopped.
- **Notification bus missing:** `notify-send || true`; message goes to the
  journal. Gate actions never depend on notifications.
- **Port race:** gate waits for `unsloth-studio-backend.service` inactive, then
  for its listening port to close (bounded, with the port-kill fallback)
  before Steam starts. If the port is still open after the bounded wait, the
  critical notification says so and Steam still starts (the gate never blocks
  gaming); reconcile retries the stop every 30 s.
- **Systemd restart during gaming:** unit `ConditionPathExists` checks
  `paused`, so `Restart=on-failure` or a manual `systemctl --user start` during
  gaming leaves the unit unstarted; the gate clears `paused` before its own
  start.
- **Remote/other-host models via Desktop while gaming:** intentionally not
  available (Desktop is quit and blocked; its API is the Studio backend). Use
  `opencode`/`pi` through LiteLLM (fallback to `08-l-warrant-officer` already
  configured).
- **Other launchers:** only Steam (scope) and GameMode-hooked games call the
  gate in this plan. Lutris/Heroic/Prism without GameMode and raw binaries are
  not gated (same limitation as the existing GameMode hooks).

## 6. Rollout and acceptance tests

1. Static checks on the diff: `nixfmt -c`, per-file `statix check`, `deadnix`;
   `nix eval .#nixosConfigurations.desktop-leto.config.home-manager.users.nicky.systemd.user.services.unsloth-studio-backend.serviceConfig.ExecStart`
   (and the other three accounts), and `nix eval` of the Desktop package and
   `programs.steam.package.drvPath` on `laptop-xps`/`laptop-hera` to prove
   they are unchanged (the Desktop wrapper differs only when `gamingGate` is
   passed).
2. On desktop-leto (one non-gaming account, then nicky):
   - with Studio backend active and Desktop open: start Steam → Desktop closes,
     backend stops, the user's Studio port closed, `steam-gaming-*.scope`
     active, first notification says paused/restartable; `unsloth-gaming-gate status`
     shows paused.
   - click Unsloth Desktop while gaming → refusal notification, no process
     starts, no backend starts (check `systemctl --user list-units` and
     `nvidia-smi`).
   - during gaming, `curl http://127.0.0.1:<port>/v1/models` is refused
     (port closed) and `nvidia-smi` shows no Studio/llama-server process;
   - quit Steam (and any game) → scope disappears, backend starts again,
     second notification says restarted; Desktop is not running; opening
     Desktop attaches (`AttachedReady`) and local requests work.
   - a freshly started backend, before any local request, holds no Studio
     VRAM (`nvidia-smi`); after a local request a model is loaded, and is
     freed by the next `begin`.
   - with Studio not active before gaming: start Steam, quit Steam → backend
     stays stopped, "not running before" notification.
   - start a GameMode-launched game (Lutris/Prism with gamemoderun) → same
     begin/end, GameMode notification plus gate notifications.
   - crash test: `kill -9` the gate wrapper while Steam is running (the scope
     stays up), then quit Steam → within 30 s `reconcile` runs `end`; check the
     backend and notification. A stale `gamemode` marker clears once
     `gamemoded -s` reports inactive (with `gamemoded` missing, the marker
     stays and `unsloth-gaming-gate reset` is the manual fallback).
   - check the `reconcile` timer is active and logout/reboot clears state.
   - test the unit condition: while paused, `systemctl --user start
     unsloth-studio-backend.service` leaves the service unstarted with
     `ConditionResult=no` (measured: `systemctl start` itself still exits 0
     when a condition skips the unit; check `systemctl --user show
     --property=ConditionResult` and that no main process ran); after `end`,
     it starts with `ConditionResult=yes`.
3. Checks for the autostart findings in §5 before calling the rollout done.

## 7. Open questions resolved at implementation time (must be checked, not
assumed)

- Does Steam write an absolute store path into `~/.config/autostart/steam.desktop`
  (bypassing `packages/steam-scoped`)? Measured check on desktop-leto. If yes,
  disable "Start Steam when I log in" in Steam's settings; if autostart is
  wanted, provide a home-manager-managed `.desktop` calling `steam` and check
  Steam does not overwrite it.
- Does Unsloth Desktop's "launch at login" write a path that bypasses
  `unsloth-desktop`? Upstream uses `tauri-plugin-autostart`; check the file on
  desktop-leto and apply the §5 rule (disable, or route through the wrapper).
- Verify `systemctl --user stop unsloth-desktop.scope` triggers a clean Tauri
  exit (no confirmation dialog; stop completes inside 25 s) on the packaged
  0.1.941-beta.
- Verify `notify-send` reaches the session from the wrapper and from the
  GameMode hook (`DBUS_SESSION_BUS_ADDRESS`); add the explicit bus path
  fallback if empty.
- Verify the unit condition path `%t/unsloth-gaming-gate/paused` expands to the
  same path the gate writes under `$XDG_RUNTIME_DIR` on desktop-leto (systemd
  `%t` = runtime dir).
