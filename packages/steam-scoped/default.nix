# Wrap a Steam package so each launch runs inside its own transient user
# systemd scope: `steam-gaming.scope`, created by `systemd-run --user --scope`.
#
# Why a scope: Steam is not a systemd unit, and its games are grandchildren
# (steam -> reaper -> pressure-vessel -> proton -> game), so a process-name scan
# is the wrong signal. A transient scope puts Steam and every process it spawns
# in one user cgroup that exists exactly while Steam (or a game it started)
# runs, and disappears when the last one exits.
#
# Nothing consumes the scope yet: no unit is stopped or started from it. This
# helper only creates the scope. A later gate can watch
# `systemctl --user is-active steam-gaming.scope` (or the cgroup) and act on the
# gaming state.
#
# What a future gate must do on desktop-leto (known Studio behavior):
# unloading a local model is NOT enough. Unsloth Studio reloads a local model on
# the next request, and a relaunched Unsloth Desktop sees no external backend
# and starts its own managed backend. While the scope is active the gate must
# therefore: quit Unsloth Desktop, stop the Studio backend service, and refuse
# to launch Desktop again until the scope is gone (the Desktop launcher wrapper
# is the enforcement point).
#
# This is a helper function, not a package. Callers pass the Steam package to
# wrap (`pkgs.steam` or `pkgs.steam.override { ... }`); the result keeps the
# same `override` and `run` interface, because the programs.steam module calls
# `package.override (prev: ...)` on whatever package it receives.
#
# Currently only hosts/desktop-leto uses it (the 6 GB RTX 3050 host where local
# inference must yield the GPU to games). It is not wired into games/steam.nix.
{ pkgs }:
let
  inherit (pkgs) systemd;
  unit = "steam-gaming";
  wrap =
    steam:
    let
      wrapped = pkgs.runCommand "steam-scoped" { } ''
        mkdir -p "$out/bin"
        # Carry the FHS wrapper's tree across except its bin/steam, which the
        # launcher below replaces; every other bin entry stays a symlink.
        for entry in ${steam}/*; do
          name="$(basename "$entry")"
          if [ "$name" = bin ]; then continue; fi
          ln -s "$entry" "$out/$name"
        done
        for entry in ${steam}/bin/*; do
          name="$(basename "$entry")"
          if [ "$name" = steam ]; then continue; fi
          ln -s "$entry" "$out/bin/$name"
        done
        cat > "$out/bin/steam" <<'LAUNCHER'
        #!${pkgs.runtimeShell}
        # Steam in the transient user scope steam-gaming.scope.
        set -u
        real="${steam}/bin/steam"
        # Without a user systemd manager there is no scope to enter: run Steam
        # directly, as before.
        if [ -S "''${XDG_RUNTIME_DIR:-}/systemd/private" ]; then
          state="$(${systemd}/bin/systemctl --user show --property=LoadState --value "${unit}.scope" 2>/dev/null || true)"
          # A loaded unit means a Steam session (or its scope) is already
          # there. Steam is single-instance: this invocation hands its
          # arguments to the running client and exits. Do not try to create
          # the scope a second time (systemd-run would fail).
          if [ "$state" != loaded ]; then
            exec ${systemd}/bin/systemd-run --user --scope --quiet --collect \
              --unit="${unit}.scope" -- "$real" "$@"
          fi
        fi
        exec "$real" "$@"
        LAUNCHER
        chmod 755 "$out/bin/steam"
      '';
    in
    wrapped
    // {
      inherit (steam) version meta run;
      # Forward the programs.steam module's function-style override
      # (`prev: { extraEnv = ...; }`) to the real Steam package, then wrap the
      # result again so the scope stays in front.
      override = f: wrap (steam.override f);
    };
in
wrap
