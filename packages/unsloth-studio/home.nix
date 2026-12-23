# Unsloth Studio (https://unsloth.ai, github.com/unslothai/unsloth) — the
# local LLM inference web UI + OpenAI/Anthropic-compatible API server — as a
# home-manager module.
#
# Studio is not in nixpkgs and upstream installs it imperatively (curl | sh
# into ~/.unsloth), so this module is activation scripts around that install.
# Extracted from users/nicky/nicky-hm.nix, where it ran
# on laptop-p16 only; it is now enabled for nicky on all five hosts. The
# two inference hosts (server-nike, laptop-p16) run the container backend
# (./container.nix); the three family hosts (laptop-xps, laptop-hera,
# desktop-leto) run this native backend with Unsloth Desktop as the UI
# (see ./desktop.nix and users/nicky/nicky-hm.nix for the backend split).
# This file is evaluated for the native hosts only (backend = "native").
#
# The Decision API (Studio → Settings → API → Decision API → "Serve
# requests") serves open System One decision models (Laya, Clef, ...) behind
# a TypeSafe-compatible POST /v1/systemone on the SAME port as the web UI.
# Harness clients (users/opencode.nix), gated on laptop-p16: the `systemone`
# MCP reads the native /mcp/decisions mount with one raw `decide` tool, and the
# systemone plugin (llm-harness-plugins/systemone) posts its packaged judgments
# to /v1/systemone with the owner key. No third-party composed MCP judgment
# server is registered: it covered the same primitive through `npx -y`, and the
# plugin covers it locally.
#
# Model and device are picked in that same panel and stored in Studio's DB
# (~/.unsloth/studio/studio.db, app_settings rows), not here — deliberately.
# The env overrides (UNSLOTH_SYSTEMONE_{MODEL,DEVICE,DISABLE}) do not supply
# a default, they LOCK the value: device_locked() makes validate() reject any
# GUI change. Leaving them unset keeps the panel editable.
#
# Fallbacks when the rows are absent or unrecognised: model
# laya-multilingual, device cpu. CPU is the deliberate one — a CUDA context
# opened in Studio's backend is never returned
# (core/systemone/laya_runtime.py), so Laya on the dGPU holds VRAM for as
# long as the backend lives, beside Strata's arena and llama-server's models.
#
# Checkpoints (core/systemone/catalog.py — this is the list the panel shows,
# and it is longer than the Laya family). The three Laya ones are subfolders of
# convaiinnovations/laya and download on first use:
#   laya-multilingual      678 MB  mmBERT-base, 1024 tok, 100+ languages
#   laya-english           846 MB  ModernBERT, 512 tok
#   laya-typed-decisions   846 MB  English, four typed-decision workflows
# The catalog also lists laya-gguf and third-party decision models (clef,
# clef-flash, kev-0.8b/4b/9b, lev, julia-1, openjev, bespoke-nimble-9b-v3), some
# flagged llama.cpp-only — that names the serving backend, not a GPU
# requirement. With device = cpu every checkpoint runs CPU-only, beside Strata
# instead of competing for the A3000; what you pay is latency. One forward pass
# on laya-multilingual is ~120 ms measured, while the autoregressive kev-* ones
# take seconds (kev-0.8b) to tens of seconds (kev-9b) per decision, and each
# swap evicts the resident model. The 120 ms checkpoint is therefore the default
# and the large ones are reached only by explicit escalation — the
# `systemone_deep` plugin tool in the harness repo.
#
# "Serve requests" itself (a DB row with no env equivalent) and "Keyless API
# access" (localhost requests skip the bearer key) stay per-install GUI
# settings.
#
# ONE INSTANCE PER USER: Studio installs per-user into $HOME and binds the
# port below, so each user enabling this needs their own port. On the
# non-inference hosts all four family accounts enable the native backend with
# Unsloth Desktop: nicky 8888, aeiuno 18888, sven 28888, aaron 38888.
# Desktop's launcher carries the user's port in UNSLOTH_DESKTOP_PORT and the
# app starts/stops its Studio backend itself — the native backend defines NO
# Studio systemd service (the container backend keeps its own unit). On the
# inference hosts only nicky runs the container instance. Other users on the
# host point their clients at http://127.0.0.1:<port>. For the container API
# to be up no matter who is logged in, the host must set
# `users.users.nicky.linger = true` - measured at these pins, linger is true
# on all five hosts.
#
# This file is the NATIVE backend only. `unsloth-studio.backend = "container"`
# (./container.nix) runs upstream's image under rootless podman instead: it is
# the supported userland on CachyOS, where install.sh, the in-place llama.cpp
# rebuilds and the self-update all behave as upstream expects. Everything below
# is gated on backend = "native", so the two never share a port.
{
  config,
  lib,
  pkgs,
  ...
}:
with lib;
let
  cfg = config.unsloth-studio;
  # NixOS runtime for the installer's out-of-store prebuilts. They are
  # generic Linux binaries and do not run as-is on NixOS (2026-11-03,
  # laptop-xps):
  #  - their PT_INTERP is /lib64/ld-linux-x86-64.so.2, which on NixOS
  #    26.05 is the stub-ld stub, so the kernel refuses to start them
  #    (llama-server exit 127, "Could not start dynamically linked
  #    executable"); the fix is exec'ing them through the store's real
  #    glibc interpreter (see llama-server-nixos below);
  #  - their C/C++ runtimes are not on the standard library search path
  #    (numpy 2.5: libstdc++.so.6, libz.so.1; torch / Unsloth's
  #    llama.cpp build: libstdc++, libgomp, libssl/libcrypto), so the
  #    service and update units get LD_LIBRARY_PATH (gcc.cc is the raw
  #    compiler drv; its lib output is the gcc-15 runtime set).
  unslothRuntimeLibs = lib.makeLibraryPath [
    pkgs.openssl
    pkgs.zlib
    pkgs.gcc.cc.lib
    pkgs.gcc.cc.libgcc
  ];
  realGlibcLd = "${pkgs.glibc}/lib/ld-linux-x86-64.so.2";

  # Unsloth Desktop (packages/unsloth-studio/desktop.nix): the native Tauri
  # front-end, wrapped in the store with the libraries its AppImage lacks and
  # the NixOS runtime variables its managed Studio backend child needs.
  desktop = pkgs.callPackage ./desktop.nix {
    inherit (cfg) port;
    runtimeLibs = unslothRuntimeLibs;
    llamaServerPath = "${config.home.homeDirectory}/.unsloth/llama.cpp/build/bin/llama-server-nixos";
  };

  # Desktop clears LD_LIBRARY_PATH for the AppImage bundle and passes the host
  # value as UNSLOTH_HOST_LD_LIBRARY_PATH, which the Python backend does not
  # read. The venv entry point is therefore wrapped so every invocation of
  # `unsloth` (Desktop's managed server, the activation bootstrap) starts with
  # the store C/C++ runtimes torch and numpy need.
  cliWrapper = pkgs.writeShellScript "unsloth-cli-wrapper" ''
    # nix-unsloth-wrapper
    export LD_LIBRARY_PATH=${unslothRuntimeLibs}''${LD_LIBRARY_PATH:+:''${LD_LIBRARY_PATH}}
    exec "$HOME/.unsloth/studio/unsloth_studio/bin/python" "$HOME/.unsloth/studio/unsloth_studio/bin/.unsloth-entry.py" "$@"
  '';

  # Native Studio connects to the LiteLLM proxy, like the container's
  # provisioned connection does: the local proxy on an inference host,
  # server-nike's proxy from every other host. Read by provision.py --native.
  nativeProvisionHost = config.commonHm.hostName or "";
  nativeProvisionConfig = pkgs.writeText "unsloth-studio-native-provision.json" (
    builtins.toJSON {
      connections = [
        {
          key = "server-nike";
          display_name = "LiteLLM (server-nike)";
          base_url =
            if nativeProvisionHost == "laptop-p16" || nativeProvisionHost == "server-nike" then
              "http://127.0.0.1:4000/v1"
            else
              "http://server-nike:4000/v1";
        }
      ];
      master_key_urls = [
        "http://server-nike:4000/v1"
        "http://127.0.0.1:4000/v1"
      ];
    }
  );
in
{
  # The `ai.slice` both inference stacks run in (see ../ai-slice.nix), imported
  # here so the budget follows the package instead of one user's config.
  imports = [
    ./container.nix
    ./handoff.nix
    ../ai-slice.nix
  ];

  options.unsloth-studio = {
    enable = mkEnableOption "Unsloth Studio (local inference web UI + API; Decision API for System One models)";

    port = mkOption {
      type = types.port;
      default = 8888;
      description = "TCP port for the Studio web UI, the OpenAI-compatible API and the Decision API (/v1/systemone).";
    };

    strataGpuHandoff = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Hand the GPU over from Strata on every model load: pin Studio's llama-server to a
        wrapper that unloads the Strata engine first (see `.unsloth/llama.cpp/build/bin/
        llama-server-handoff`). Only meaningful on the host that runs `strata` with
        `strata.enable`; elsewhere it would pin a binary path that may not exist yet.
      '';
    };
  };

  config = mkIf (cfg.enable && cfg.backend == "native") {
    # Unsloth Desktop (the native Tauri front-end): a store-wrapped AppImage
    # (packages/unsloth-studio/desktop.nix). It shares the native backend
    # below (`~/.unsloth/studio`): the app starts/stops that backend itself on
    # launch (there is no Studio systemd service) and attaches to a backend
    # already running on its port. The store package installs the menu entry
    # and the icons; it cannot self-update from the store, so bump
    # ./desktop.nix to update the app.
    home.packages = [ desktop ];

    # Install Studio from the official installer script (same pattern as
    # Tresorit in nicky-hm.nix). install.sh puts the CLI at
    # ~/.local/bin/unsloth, the venv under ~/.unsloth/studio/unsloth_studio
    # and data under ~/.local/share/unsloth. UNSLOTH_SKIP_AUTOSTART=1 is the
    # installer's documented non-interactive switch for piped installs (the
    # "Start now?" prompt also only appears on a tty, so hm activation is
    # non-interactive either way); Desktop starts the backend on launch.
    # timeout prevents a hung switch.
    #
    # The trigger is a health probe, not just file existence: an interrupted
    # install (a laptop sleeping or the lid closing mid-run) leaves every
    # file the -x checks see but the venv half-resolved - on 2026-11-02 an
    # update interrupted on laptop-xps left it without the backend's web
    # stack, and every `unsloth studio` boot died on `import uvicorn` in a
    # 15 s crash loop until a rebuild re-ran the installer. The probe
    # imports exactly the two modules the backend needs to serve (no torch,
    # so it is fast on a healthy venv); a miss re-runs install.sh, whose
    # manifest/cache make that a targeted repair of the missing packages
    # rather than a full reinstall.
    # Ordered before reloadSystemd so the install, Desktop-version update and
    # LiteLLM provisioning below finish before Home Manager reloads user units.
    home.activation.installUnsloth = lib.hm.dag.entryBetween [ "reloadSystemd" ] [ "writeBoundary" ] ''
      venv_python="$HOME/.unsloth/studio/unsloth_studio/bin/python"
      if [ ! -x "$HOME/.local/bin/unsloth" ] || [ ! -x "$venv_python" ] \
         || ! "$venv_python" -c "import uvicorn, fastapi" >/dev/null 2>&1; then
        echo "Installing Unsloth Studio (or repairing a broken install)..."
        # One bash -c with pipefail so a curl failure is not masked by the
        # right-hand sh (and so $DRY_RUN_CMD guards the whole pipeline, not
        # just the left side). The installer env vars go on the sh side.
        # The installer script itself is pinned by hash (fetched by Nix at
        # build time); only the payload it downloads from upstream remains
        # mutable. pipefail: a failed fetch must not be masked by `sh`.
        #
        # The activation runs as the home-manager system service, whose PATH
        # is a fixed handful of coreutils/findutils/grep/sed/systemd bins -
        # no curl, awk, tar, gzip or xz. install.sh hard-fails its dependency
        # check without curl (or wget) and uses awk for its space check, so
        # on a NixOS host the first run dies with "missing: curl (or wget)"
        # and "awk: command not found" (2026-11-02 on laptop-xps). It only
        # ever worked on hosts where install.sh ran from a normal user
        # environment (laptop-p16 is CachyOS, /usr/bin has all of this).
        # Prepend the standard tools it needs; the rest (find, sed, grep,
        # coreutils) the activation PATH already carries.
        #
        # nodejs_24 is there on purpose: without a suitable Node on PATH the
        # installer downloads a prebuilt nodejs.org binary, which is a
        # dynamically linked glibc executable that NixOS refuses to run
        # (2026.11 laptop-xps: /lib64/ld-linux-x86-64.so.2 is the stub-ld
        # stub, the node step died with "NixOS cannot run dynamically linked
        # executables", and the failed setup rolled the whole install back).
        # setup.sh has a documented system-Node path instead ("install Node
        # >= 20.19 with npm >= 11 yourself and re-run"), so we hand it one.
        # It must be 24, not 22: node 22 ships npm 10, below the npm >= 11
        # floor, and the decision code rejects it.
        $DRY_RUN_CMD ${pkgs.bash}/bin/bash -o pipefail -c '
          export PATH=${
            lib.makeBinPath [
              pkgs.bash
              pkgs.curl
              pkgs.gawk
              pkgs.gnutar
              pkgs.gzip
              pkgs.xz
              pkgs.git
              pkgs.python3
              pkgs.nodejs_24
            ]
          }:$PATH
          # The PyPI wheels in the venv (numpy/torch) need the store C/C++
          # runtimes to import; without this the installer `import torch`
          # classification and any probe against the venv fail on NixOS.
          # (Bare $VAR on purpose: a dollar-brace form would be a Nix
          # interpolation inside this string.)
          export LD_LIBRARY_PATH=${unslothRuntimeLibs}:$LD_LIBRARY_PATH
          env UNSLOTH_SKIP_AUTOSTART=1 NO_COLOR=1 ${pkgs.bash}/bin/sh ${
            pkgs.fetchurl {
              url = "https://unsloth.ai/install.sh";
              sha256 = "sha256-PwZ3UDTSAlLJ6tFnFv1fKLCTIxgwuuIsWuSgCFb73ac=";
            }
          }
        ' </dev/null || echo "unsloth-studio: installer failed (see output above); continuing" >&2
        # The line above swallows the installer's own failure, so verify the
        # install actually landed: a failed repair must be reported as such
        # here, not rediscovered as the next crash loop. (A venv that was
        # never created reports the same way.)
        if ! "$venv_python" -c "import uvicorn, fastapi" >/dev/null 2>&1; then
          echo "unsloth-studio: install ran but the backend is still missing its web stack; re-run the rebuild to retry" >&2
        fi
      fi
      # The Desktop app rejects a backend older than its desktop protocol
      # version. Update the native Studio once per Desktop version change
      # (first switch to the native backend included), with the same
      # nodejs_24 PATH and store LD_LIBRARY_PATH the setup.sh torch import
      # needs (see the installer comment above).
      desktop_marker="$HOME/.unsloth/studio/.nix-desktop-version"
      if [ "$(cat "$desktop_marker" 2>/dev/null || true)" != "${desktop.passthru.desktopVersion}" ]; then
        echo "unsloth-studio: updating native backend for Unsloth Desktop ${desktop.passthru.desktopVersion}..."
        if $DRY_RUN_CMD env \
             PATH=${lib.makeBinPath [ pkgs.nodejs_24 ]}:$PATH \
             LD_LIBRARY_PATH=${unslothRuntimeLibs}:$LD_LIBRARY_PATH \
             "$HOME/.local/bin/unsloth" studio update; then
          $DRY_RUN_CMD printf '%s\n' "${desktop.passthru.desktopVersion}" > "$desktop_marker"
        else
          echo "unsloth-studio: backend update failed; Desktop will report the backend as stale" >&2
        fi
      fi
      # Wrap the venv CLI entry point with the NixOS runtime (see cliWrapper
      # above); re-apply after every install/update because the installer
      # rewrites bin/unsloth.
      cli="$HOME/.unsloth/studio/unsloth_studio/bin/unsloth"
      if [ -f "$cli" ] && ! ${pkgs.gnugrep}/bin/grep -q 'nix-unsloth-wrapper' "$cli" 2>/dev/null; then
        $DRY_RUN_CMD ${pkgs.coreutils}/bin/cp -f "$cli" "$HOME/.unsloth/studio/unsloth_studio/bin/.unsloth-entry.py"
        $DRY_RUN_CMD ${pkgs.coreutils}/bin/install -m755 ${cliWrapper} "$cli"
      fi

      # Unsloth Desktop starts/stops the Studio backend itself on launch; there
      # is no Studio systemd service on this backend. Provision the LiteLLM
      # connection into the native Studio database here, so the first Desktop
      # launch is already configured. If the database does not exist yet,
      # start the backend briefly with the same command Desktop's managed
      # server runs, wait for it, provision, and stop it. The marker keeps
      # ordinary boots and switches from re-running the full provisioning,
      # but every switch still refreshes the connection's model list so a
      # rename on the LiteLLM proxy (for example a rank-name prefix change)
      # reaches Studio without a manual re-provision.
      if [ -x "$venv_python" ] && [ -x "$HOME/.local/bin/unsloth" ]; then
        provision_state="${./provision.py} ${nativeProvisionConfig}"
        provision_marker="$HOME/.unsloth/studio/.nix-litellm-provisioned"
        if [ ! -s "$HOME/.unsloth/studio/studio.db" ] || [ "$(cat "$provision_marker" 2>/dev/null || true)" != "$provision_state" ]; then
          init_pid=""
          if [ ! -s "$HOME/.unsloth/studio/studio.db" ]; then
            echo "unsloth-studio: initializing the native Studio database for Unsloth Desktop..."
            $DRY_RUN_CMD env \
              PATH=${lib.makeBinPath [ pkgs.nodejs_24 ]}:$PATH \
              LD_LIBRARY_PATH=${unslothRuntimeLibs}:$LD_LIBRARY_PATH \
              "$HOME/.local/bin/unsloth" studio --api-only -H 127.0.0.1 -p ${toString cfg.port} \
              >"$HOME/.unsloth/studio/desktop-init.log" 2>&1 &
            init_pid=$!
          fi
          if $DRY_RUN_CMD "$venv_python" ${./provision.py} --native --wait 120 --config ${escapeShellArg (toString nativeProvisionConfig)}; then
            $DRY_RUN_CMD printf '%s\n' "$provision_state" > "$provision_marker"
          else
            echo "unsloth-studio: LiteLLM provisioning failed; it retries on the next switch" >&2
          fi
          if [ -n "$init_pid" ]; then
            $DRY_RUN_CMD kill "$init_pid" 2>/dev/null || true
            wait "$init_pid" 2>/dev/null || true
          fi
        else
          if $DRY_RUN_CMD "$venv_python" ${./provision.py} --native --refresh --wait 0 --config ${escapeShellArg (toString nativeProvisionConfig)}; then
            :
          else
            echo "unsloth-studio: LiteLLM model-list refresh failed; it retries on the next switch" >&2
          fi
        fi
      fi

      # The native installer writes its own "Unsloth Studio" web-UI shortcut.
      # The menu entry now comes from the Desktop package; drop the installer's
      # shortcut so the two do not compete (the installer recreates it on an
      # update, so this runs on every activation).
      $DRY_RUN_CMD rm -f "$HOME/.local/share/applications/unsloth-studio.desktop"
    '';

    home.file = {
      # Model-load hook for the Strata host: Studio spawns this instead of the
      # managed llama-server (LLAMA_SERVER_PATH, set in the Desktop launcher
      # and on the container unit's environment), so the GPU is freed at the
      # moment a model is picked. It lives in build/bin beside the real binary
      # on purpose, for two reasons: Studio globs libggml-*.so next to the
      # binary it runs (a shim elsewhere would read as a CPU-only build), and
      # _is_unsloth_managed_binary / _llama_install_root only resolve a binary
      # under ~/.unsloth/llama.cpp (pinned elsewhere, Studio would treat
      # llama.cpp as user-owned and stop offering its updates). exec'ing the
      # real binary keeps $ORIGIN, backend loading and `unsloth studio update`
      # (which rebuilds llama-server in place) intact; if a rebuild ever
      # removes this file, discovery falls through to the managed binary and
      # the link comes back on the next switch.
      ".unsloth/llama.cpp/build/bin/llama-server-handoff" = lib.mkIf cfg.strataGpuHandoff {
        executable = true;
        text = ''
          #!/usr/bin/env bash
          # Free the GPU (unload Strata) before Studio's llama-server allocates.
          # Never fails the load for the handoff's sake: if Strata is down or
          # still busy the helper warns on stderr and llama-server starts
          # anyway. That is deliberate - the card may still have room for a
          # small model (the helper's own budget follows its wait=), and a hard
          # failure here would block every load on a busy 125B endpoint even
          # when this model would have fitted. llama.cpp reports its own
          # cudaMalloc failure if it truly does not fit.
          set -u
          root="$HOME/.unsloth/llama.cpp"
          real="''${LLAMA_SERVER_REAL:-}"
          if [ -z "$real" ]; then
            for candidate in "$root/build/bin/llama-server" "$root/llama-server"; do
              [ -x "$candidate" ] && { real="$candidate"; break; }
            done
          fi
          if [ -z "$real" ] || [ ! -x "$real" ]; then
            echo "llama-server-handoff: no llama-server under $root" >&2
            exit 127
          fi
          if [ "$real" = "$0" ]; then
            echo "llama-server-handoff: refusing to exec itself ($real)" >&2
            exit 127
          fi

          # Capability probes never touch the GPU: do not evict Strata for them.
          for arg in "$@"; do
            case "$arg" in
              --version | --help | -h | --list-devices | --build-info) exec "$real" "$@" ;;
            esac
          done

          "$HOME/.local/bin/unsloth-studio-free-gpu.sh" || true
          exec "$real" "$@"
        '';
      };
      # Interpreter shim for the non-Strata (NixOS) hosts: Studio spawns this
      # instead of the managed llama-server (LLAMA_SERVER_PATH, set on the
      # unit below). Unsloth's prebuilt llama.cpp is a generic Linux binary
      # whose PT_INTERP is /lib64/ld-linux-x86-64.so.2 - the stub-ld stub on
      # NixOS 26.05 - so the kernel refuses to start it (exit 127, 2026-11-03
      # on laptop-xps: "Could not start dynamically linked executable").
      # exec'ing the binary through the store's real glibc interpreter is
      # equivalent, and LD_LIBRARY_PATH supplies the C/C++ runtimes the
      # prebuilt links against (see the let-block). Same home as the handoff
      # (build/bin) for the same libggml-glob / managed-binary reasons, and
      # the same recovery if an update replaces build/bin: the pin comes back
      # on the next switch.
      #
      # The cd before exec is load-bearing: executed through an explicit
      # interpreter, the kernel reports the INTERPRETER as /proc/self/exe,
      # and llama.cpp's backend discovery (ggml-backend-reg.cpp) enumerates
      # the exe's directory for libggml-cpu-*.so - it would scan the glibc
      # store dir, find nothing, and die "no backends are loaded" (silent in
      # release builds). Its documented fallback search path is the current
      # directory, so run from the binary's own dir (2026-11-03, laptop-xps).
      ".unsloth/llama.cpp/build/bin/llama-server-nixos" = lib.mkIf (!cfg.strataGpuHandoff) {
        executable = true;
        text = ''
          #!/usr/bin/env bash
          bin_dir="$(cd "$(dirname "$0")" && pwd)"
          real="$bin_dir/llama-server"
          if [ ! -x "$real" ] || [ "$real" = "$0" ]; then
            echo "llama-server-nixos: no real llama-server at $real" >&2
            exit 127
          fi
          export LD_LIBRARY_PATH=${unslothRuntimeLibs}:$LD_LIBRARY_PATH
          # llama.cpp finds its ggml backends via the exe dir or the cwd;
          # through an explicit interpreter the exe dir is the glibc store
          # dir, so the cwd has to be the binary's own directory.
          cd "$bin_dir" || exit 127
          exec ${realGlibcLd} "$real" "$@"
        '';
      };
    };
  };
}
