{
  description = "NixOS configuration";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";
    # Fast-moving AI tooling (opencode, opencode-desktop, herdr,
    # jetbrains-toolbox, vscode) for all four family accounts
    # (users/ai-pkgs.nix) is overlaid from unstable on top of the stable
    # base; pi-coding-agent, hermes-agent, magpie, deepseek-harness, freehand,
    # dial and rea are packaged in-tree. See overlays/ai-unstable.nix.
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";
    home-manager.url = "github:nix-community/home-manager/release-26.05";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";
    nixos-hardware.url = "github:NixOS/nixos-hardware/master";
    # agenix: age-encrypted secrets managed in git. Encrypted .age files are
    # committed; private keys stay in the gitignored age-keys/ and on each host.
    agenix.url = "github:ryantm/agenix";
    # Snapshot testing for the generated config fragments (namaka.lib.load).
    # Pinned tag; nix-unit/namaka binaries come from nixpkgs.
    namaka.url = "github:nix-community/namaka/v0.2.1";
    namaka.inputs.nixpkgs.follows = "nixpkgs";
    namaka.inputs.haumea.inputs.nixpkgs.follows = "nixpkgs";
    # Strata (github.com/Niko1221/Strata) is not a flake input: packages/strata
    # fetches it directly with fetchFromGitHub, pinned to v0.2.49 (engine 0.1.101).
    # The engine is a separately-versioned CUDA build (engine.nix) and
    # the desktop AppImage is a separate package (desktop.nix), version-locked to
    # the Terminal in the flake declaration. (Since 0.2.16 the engine is an
    # "engine component" with a per-file SHA-256 manifest — both the Terminal and
    # the desktop app install models through setup.py in CONTROL mode, writing
    # exe: "component:strata-engine". The store engine is installed into the
    # component folder by the wrapper and by strata-server.)
    # hermes-agent packaging (packages/hermes-agent): builds the upstream
    # uv.lock into a Python virtualenv. Pin all three to this repo's
    # nixpkgs-unstable so there is a single evaluation of nixpkgs.
    pyproject-nix.url = "github:nix-community/pyproject.nix";
    pyproject-nix.inputs.nixpkgs.follows = "nixpkgs-unstable";
    pyproject-build-systems.url = "github:pyproject-nix/build-system-pkgs";
    pyproject-build-systems.inputs.pyproject-nix.follows = "pyproject-nix";
    pyproject-build-systems.inputs.uv2nix.follows = "uv2nix";
    pyproject-build-systems.inputs.nixpkgs.follows = "nixpkgs-unstable";
    uv2nix.url = "github:pyproject-nix/uv2nix";
    uv2nix.inputs.pyproject-nix.follows = "pyproject-nix";
    uv2nix.inputs.nixpkgs.follows = "nixpkgs-unstable";
  };

  outputs =
    {
      self,
      nixpkgs,
      nixpkgs-unstable,
      home-manager,
      nixos-hardware,
      agenix,
      namaka,
      uv2nix,
      pyproject-nix,
      pyproject-build-systems,
      ...
    }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        config = {
          allowUnfree = true;
          # License acceptance for NVIDIA's proprietary driver. nvidia-x11's
          # generic.nix substitutes a throw for `src` when acceptLicense is
          # false *and* the branch carries no open modules; every branch this
          # flake uses now has them (620 on desktop-leto, 595 on the other
          # Ampere hosts), so the throw is never reached there. Kept as the
          # explicit acceptance of the unfree license. Inert for every other
          # package.
          nvidia.acceptLicense = true;
        };
      };
      # Stable pkgs (nixpkgs) are the base for every user; only the AI tooling
      # list in overlays/ai-unstable.nix is swapped to unstable builds, and only
      # for the family accounts (nicky, aeiuno, sven, aaron — see
      # users/ai-pkgs.nix). The kids are on it too: they learn to code with the
      # same tooling as the adults.
      unstablePkgs = import nixpkgs-unstable {
        inherit system;
        config.allowUnfree = true;
      };
      # Hermes Agent (Nous Research) built from upstream uv.lock via uv2nix.
      hermesAgent = unstablePkgs.callPackage ./packages/hermes-agent {
        inherit uv2nix pyproject-nix pyproject-build-systems;
      };
      browseros = pkgs.callPackage ./packages/browseros { };
      aiOverlay = import ./overlays/ai-unstable.nix {
        inherit unstablePkgs;
        inherit hermesAgent browseros;
      };
    in
    {
      devShells.${system}.default = pkgs.mkShell {
        packages = with pkgs; [
          nixpkgs-fmt # legacy formatter; nixfmt (RFC style) is the target (see plan)
          nixfmt # RFC-style formatter: `nix fmt`
          deadnix # dead-code detection for Nix
          statix # Nix lint/anti-pattern checks
          nil
          nix-output-monitor
          nvd
          rage
          git
          jq
          ripgrep
          fd
          bat
          eza
          direnv
          shellcheck
          # Secrets management (agenix CLI + age for encrypting/decrypting).
          agenix.packages.${system}.default
          age
        ];
      };

      # `nix fmt` target (RFC-style). Bulk reformat is deferred until the
      # Phase 0/2 cleanups land, so CI does not enforce formatting yet.
      formatter.${system} = pkgs.nixfmt;

      checks.${system} =
        let
          lib' = pkgs.lib;

          # Shell scripts: those generated by our modules AND hand-written repo
          # scripts read from the tree (usb-scan, the two data-volume stage
          # scripts, age-audit, preboot-key-check). This check parses every entry
          # (bash -n) and runs shellcheck at error level. It does not execute them;
          # a few are also executed by other checks (age-audit by age-secrets,
          # citation-check by citations), so "parse-only" describes THIS check,
          # not their total coverage.
          scriptFiles = {
            ssh-user-keys = pkgs.writeText "ssh-user-keys.sh" self.nixosConfigurations.laptop-xps.config.systemd.services.ssh-user-keys.script;
            home-readmes = pkgs.writeText "home-readmes.sh" self.nixosConfigurations.laptop-xps.config.systemd.services.home-readmes.script;
            syncthing-acl =
              pkgs.writeText "syncthing-acl.sh"
                self.nixosConfigurations.laptop-xps.config.system.activationScripts."syncthing-acl".text;
            hera-syncthing-data = pkgs.writeText "hera-syncthing-data.sh" self.nixosConfigurations.laptop-hera.config.systemd.services.syncthing-hera-data-dir.script;
            # Round 23 (A-M3) / round 24 (A-LOW-1, B-F-D): both syncthing
            # activation scripts embed the hasSyncMount literal (`true` on
            # laptop-hera/server-nike, `false` on the rest), so each literal
            # spelling is its own shell text. `syncthing-acl` above covers the
            # false shape; these three add the true-literal acl and data-dir
            # plus the false-literal data-dir, so CI syntax-checks both shapes
            # of both scripts (round 24 closed the false-literal data-dir gap
            # that the round-23 comment wrongly claimed was covered).
            hera-syncthing-acl =
              pkgs.writeText "hera-syncthing-acl.sh"
                self.nixosConfigurations.laptop-hera.config.system.activationScripts."syncthing-acl".text;
            hera-syncthing-data-dir =
              pkgs.writeText "hera-syncthing-data-dir.sh"
                self.nixosConfigurations.laptop-hera.config.system.activationScripts."syncthing-data-dir".text;
            xps-syncthing-data-dir =
              pkgs.writeText "xps-syncthing-data-dir.sh"
                self.nixosConfigurations.laptop-xps.config.system.activationScripts."syncthing-data-dir".text;
            usb-scan = pkgs.writeText "usb-scan.sh" (builtins.readFile ./services/usb-scan.sh);
            # The free-game LAN reachability test (games/free-games.nix): it is
            # the only check for the module's port claims, so its shell logic is
            # syntax-checked here.
            free-games-lan-test = pkgs.writeText "free-games-lan-test.sh" (
              builtins.readFile ./scripts/free-games-lan-test.sh
            );
            # The /data rollout on desktop-leto (ops/plans/
            # 2026-12-04-desktop-leto-data-volume.md): these two move a live
            # PostgreSQL cluster and gate a mount, so their shell logic is checked
            # here rather than on the machine.
            data-volume-prepare = pkgs.writeText "data-volume-prepare.sh" (
              builtins.readFile ./scripts/data-volume-prepare.sh
            );
            data-volume-verify = pkgs.writeText "data-volume-verify.sh" (
              builtins.readFile ./scripts/data-volume-verify.sh
            );
            citation-probe = pkgs.writeText "citation-probe.sh" (
              builtins.readFile ./scripts/citation-content-probe.sh
            );
            age-audit = pkgs.writeText "age-audit.sh" (builtins.readFile ./scripts/age-audit.sh);
            preboot-key-check = pkgs.writeText "preboot-key-check.sh" (
              builtins.readFile ./scripts/preboot-key-check.sh
            );
            natural-scroll = pkgs.writeText "natural-scroll.sh" self.nixosConfigurations.laptop-xps.config.home-manager.users.nicky.home.activation.setNaturalScroll.data;
            unsloth-free-gpu =
              pkgs.writeText "unsloth-free-gpu.sh"
                self.nixosConfigurations.laptop-p16.config.home-manager.users.nicky.home.file.".local/bin/unsloth-studio-free-gpu.sh".text;
            unsloth-unload =
              pkgs.writeText "unsloth-unload.sh"
                self.nixosConfigurations.laptop-p16.config.home-manager.users.nicky.home.file.".local/bin/unsloth-studio-unload.sh".text;
            # The Strata /data migration (packages/strata/home.nix): it moves
            # ~116 GB of model files, so its shell logic is checked here rather
            # than in someone's live session.
            strata-data-volume = pkgs.writeText "strata-data-volume.sh" self.nixosConfigurations.laptop-p16.config.home-manager.users.nicky.home.activation.strata-dataOnDataVolume.data;
            # No llama-server-handoff entry: it is the native-only in-load shim
            # (packages/unsloth-studio/home.nix), and laptop-p16 - the only host
            # with strataGpuHandoff - runs the container backend, where llama.cpp
            # is baked into the image (see packages/unsloth-studio/handoff.nix).
            # The file therefore exists in no configuration; referencing it broke
            # this check.
          };

          # Scripts that are already derivations (built by writeShellScript).
          scriptPaths = [
            (builtins.head self.nixosConfigurations.laptop-xps.config.home-manager.users.sven.systemd.user.services.flatpak-install.Service.ExecStart)
          ];

          # The runtime tree of the strata package (its share/strata). The check
          # below drives the REAL strata_control/user_args.py through this, so an
          # upstream API change is caught here instead of in someone's runtime
          # directory. It is the runtime derivation only: no CUDA engine.
          strataShare = (pkgs.callPackage ./packages/strata { }).passthru.runtimeShare;

          # Only our kid-game profiles: the nixpkgs lxc profiles include
          # <tunables/global>, which is not in the build sandbox.
          apparmorProfiles = lib'.mapAttrs (name: policy: pkgs.writeText "${name}.profile" policy.profile) (
            lib'.filterAttrs (
              name: _: lib'.hasPrefix "kid-" name
            ) self.nixosConfigurations.laptop-xps.config.security.apparmor.policies
          );
        in
        {
          parse-all = pkgs.runCommandLocal "parse-all" { nativeBuildInputs = [ pkgs.nix ]; } ''
            set -euo pipefail
            # The sandbox cannot write /nix/var/nix; give Nix a private state dir.
            export HOME=$TMPDIR
            export NIX_STATE_DIR=$TMPDIR/nix
            export NIX_LOG_DIR=$TMPDIR/nix/log
            export NIX_CONF_DIR=$TMPDIR/etc
            mkdir -p "$NIX_STATE_DIR" "$NIX_LOG_DIR" "$NIX_CONF_DIR"
            cd ${self}
            n=0
            while IFS= read -r -d "" f; do
              nix-instantiate --parse "$f" >/dev/null
              n=$((n+1))
            done < <(find . -name '*.nix' -not -path './.git/*' -print0)
            [ "$n" -ge 100 ] || { echo "parse-all: enumerated only $n .nix files - refusing to pass" >&2; exit 1; }
            touch $out
          '';

          # Every numeric citation in this repo (`some/file.nix:NNN-NNN`) must point
          # at lines that exist in a file that name can denote. Mechanical, and worth
          # enforcing: the audit rounds of one change produced several citations that
          # read well and were off - a range past the end of a 134-line file, a
          # comment line quoted as code, a range shifted by one after an edit, a
          # citation of a file that is not in the tree. A citation passes if any
          # reading of the name (tracked repo path, tracked repo basename, a file of
          # the pinned nixpkgs / activation-program / agenix sources) lands inside the
          # file's length, and a name that is only satisfied by a gitignored checkout
          # is no reading at all: on a working checkout repo files resolve from
          # git's index; inside this sandbox the script uses its store-copy
          # branch (no git in nativeBuildInputs, no .git in the source copy), so
          # a gitignored checkout is moot there. It checks
          # length, not meaning - see the Known-limits block in the script.
          citations =
            pkgs.runCommandLocal "citations"
              {
                nativeBuildInputs = [
                  pkgs.coreutils
                  pkgs.findutils
                  pkgs.gawk
                  pkgs.gnugrep
                ];
                PIN_NIXPKGS = "${nixpkgs.outPath}";
                PIN_STC = "${pkgs.switch-to-configuration-ng.src}";
                PIN_AGENIX = "${agenix.outPath}";
              }
              ''
                set -euo pipefail
                cd ${self}
                sh scripts/citation-check.sh
                touch $out
              '';

          hosts-eval = pkgs.runCommandLocal "hosts-eval" { } (
            ''
              cat > $out <<'EOF'
            ''
            + builtins.concatStringsSep "\n" (
              map (
                h:
                builtins.unsafeDiscardStringContext
                  self.nixosConfigurations.${h}.config.system.build.toplevel.drvPath
              ) (builtins.attrNames self.nixosConfigurations)
            )
            + ''
              EOF
              test -s $out || { echo "hosts-eval: no hosts derived from nixosConfigurations" >&2; exit 1; }
            ''
          );

          # Secret/recipient audit (zeplan.md §2.3): secrets.nix evaluates,
          # every declared key is well-formed, and every .age file's recipient
          # set equals the set declared for it. Runs with the same scope on
          # every machine (CI included): the key-store integrity checks
          # (keypair pairing + decryptability) need the gitignored private
          # keys, which the flake source cannot carry — those run manually on
          # the key-store machine (scripts/age-audit.sh repo ssh-keys), which
          # scripts/agenix-rekey.sh does on every rekey.
          age-secrets =
            pkgs.runCommandLocal "age-secrets"
              {
                nativeBuildInputs = [
                  pkgs.nix
                  pkgs.jq
                  pkgs.openssl
                ];
              }
              ''
                set -euo pipefail
                export HOME=$TMPDIR
                export NIX_STATE_DIR=$TMPDIR/nix
                export NIX_LOG_DIR=$TMPDIR/nix/log
                export NIX_CONF_DIR=$TMPDIR/etc
                mkdir -p "$NIX_STATE_DIR" "$NIX_LOG_DIR" "$NIX_CONF_DIR"
                cd ${self}
                bash scripts/age-audit.sh repo
                touch $out
              '';

          unit = pkgs.runCommandLocal "nix-unit" { nativeBuildInputs = [ pkgs.nix-unit ]; } ''
            export HOME=$TMPDIR
            export NIX_STATE_DIR=$TMPDIR/nix
            export NIX_LOG_DIR=$TMPDIR/nix/log
            export NIX_CONF_DIR=$TMPDIR/etc
            mkdir -p "$NIX_STATE_DIR" "$NIX_LOG_DIR" "$NIX_CONF_DIR"
            cd ${self}
            nix-unit --gc-roots-dir "$TMPDIR/gcroots" tests/unit.nix > $out
          '';

          snapshots = pkgs.runCommandLocal "namaka-snapshots" { } ''
            defs=$(find ${./tests/snapshots} -maxdepth 2 -name '*.nix' -not -path '*/_snapshots/*' | wc -l)
            [ "$defs" -ge 1 ] || { echo "snapshots: no snapshot definitions under tests/snapshots" >&2; exit 1; }
            test '${
              builtins.toJSON (
                namaka.lib.load {
                  src = ./tests/snapshots;
                  inputs = {
                    flake = self;
                  };
                }
              )
            }' = '{}'
            touch $out
          '';

          scripts-syntax =
            pkgs.runCommandLocal "scripts-syntax"
              {
                nativeBuildInputs = [
                  pkgs.bash
                  pkgs.shellcheck
                ];
              }
              ''
                set -euo pipefail
                ${lib'.concatMapStringsSep "\n" (f: ''
                  bash -n ${f}
                  shellcheck -s bash -S error -e SC1091,SC2148 ${f}
                '') (lib'.attrValues scriptFiles ++ scriptPaths)}
                touch $out
              '';

          apparmor-parse =
            pkgs.runCommandLocal "apparmor-parse"
              {
                nativeBuildInputs = [ pkgs.apparmor-parser ];
              }
              ''
                set -euo pipefail
                ${lib'.concatMapStringsSep "\n" (f: "apparmor_parser -Q ${f}") (lib'.attrValues apparmorProfiles)}
                touch $out
              '';

          # services/printing.nix replaces nixpkgs' set -e ensure-printers script
          # with one that warns (and exits 0) when a printer is switched off.
          # The offline branch is the whole point, so run it here: a probe against
          # TEST-NET-1 must take ~1 s, print the WARNING, and succeed.
          printing-script =
            pkgs.runCommandLocal "printing-script"
              {
                nativeBuildInputs = [ pkgs.cups ];
              }
              ''
                set -euo pipefail
                export XDG_RUNTIME_DIR=$TMPDIR/rt
                mkdir -p "$XDG_RUNTIME_DIR"

                guard=${
                  (pkgs.callPackage ./packages/printing/ensure-printers.nix {
                    ensurePrinters = [ ];
                  }).passthru.ensurePrinter
                }

                # 192.0.2.0/24 is TEST-NET-1: never routable, so this is the
                # "printer switched off" path without needing a real dead address.
                start=$SECONDS
                "$guard" Offline ipps://192.0.2.99/ipp/print everywhere Offline B31 \
                  >log 2>&1
                elapsed=$((SECONDS - start))

                grep -q 'WARNING: printer Offline (ipps://192.0.2.99/ipp/print) is off or unreachable' log
                grep -q 'skipped: queue not created/refreshed' log
                # The probe replaces a 30 s lpadmin timeout; allow slack for CI.
                [ "$elapsed" -lt 10 ] || { echo "probe took ''${elapsed}s, expected <10s" >&2; exit 1; }
                # A skipped queue is remembered for the retry timer.
                [ "$(cat "$XDG_RUNTIME_DIR/ensure-printers/Offline.attempts")" = 1 ]
                touch $out
              '';

          python-compile = pkgs.runCommandLocal "python-compile" { nativeBuildInputs = [ pkgs.python3 ]; } ''
            python3 -c 'compile(open("${./packages/strata/config_patch.py}").read(), "config_patch.py", "exec")'
            touch $out
          '';

          strata-fail-closed =
            pkgs.runCommandLocal "strata-fail-closed"
              {
                nativeBuildInputs = [
                  pkgs.python3
                  pkgs.coreutils
                ];
              }
              ''
                export STRATA_HOME=$TMPDIR/strata
                export XDG_DATA_HOME=$TMPDIR/xdg
                mkdir -p "$STRATA_HOME"
                # How the package calls it: share, "vision encoder shipped",
                # component folder name (argv[3]).
                comp=0.1.64-linux-x86_64-cuda
                patch() { python3 ${./packages/strata/config_patch.py} ${strataShare} "$1" "$comp"; }

                # 1. a config with no expert-cache: the module enforces it.
                printf '{"args":["--max-context","4096"]}' > "$STRATA_HOME/strata-good.json"
                patch true
                grep -q -- '--expert-cache' "$STRATA_HOME/strata-good.json"

                # 2. an unchanged rerun must leave the file alone: strata-server picks
                #    the served model by mtime, so rewriting reorders what is served.
                m1=$(stat -c %Y "$STRATA_HOME/strata-good.json")
                sleep 1
                patch true
                m2=$(stat -c %Y "$STRATA_HOME/strata-good.json")
                [ "$m1" = "$m2" ] || { echo "config rewritten on an unchanged rerun" >&2; exit 1; }

                # 3. a config with expert-cache + user_args: user_args must be preserved,
                #    and the module doesn't touch any of them (all tuning left to setup).
                printf '{"args":["--expert-cache","auto","--spec","4"],"args_written":["--expert-cache","auto","--spec","4"],"user_args":["--max-context","4096","--vram-reserve-mib","0","--control-vector","/cv.gguf"]}' > "$STRATA_HOME/strata-ua.json"
                patch true
                python3 -c '
                import json, sys
                cfg = json.load(open(sys.argv[1]))
                ua = cfg.get("user_args") or []
                assert "--max-context" in ua, ua
                assert "--vram-reserve-mib" in ua, ua
                assert "--control-vector" in ua, ua
                a = cfg["args"]
                assert "--expert-cache" in a, a
                ' "$STRATA_HOME/strata-ua.json"

                # 4. the upgrade case: a config written before 0.2.0 has no
                #    "args_written" and may hold engine options setup.py does not know
                #    (the calibrated ones are the module's, but -adapt-swaps /
                #    -adapt-decay are the person's). The expert-cache must be present
                #    but those hand edits must survive, and no "args_written" may be
                #    invented for them or the next `strata --setup` drops them.
                printf '{"args":["--expert-cache","auto","--spec","4","--adapt-swaps","160","--adapt-decay","0.97"]}' > "$STRATA_HOME/strata-old.json"
                patch true
                grep -q -- '--adapt-swaps' "$STRATA_HOME/strata-old.json"
                grep -q -- '--adapt-decay' "$STRATA_HOME/strata-old.json"
                if grep -q -- 'args_written' "$STRATA_HOME/strata-old.json"; then
                  echo "args_written invented for a pre-0.2.0 config" >&2; exit 1
                fi

                # 5. the encoder is shipped (argv[2] = true): the images answer
                #    from setup is the person's choice, so its "vision" block must
                #    stay - otherwise `strata --setup --vision yes` would be undone
                #    at every start, by this script or by strata-server's run of it.
                printf '{"args":["--expert-cache","auto"],"vision":{"encoder":"/x/strata-vision"}}' > "$STRATA_HOME/strata-vis.json"
                patch true
                # the block itself, not just the key: a script that wrote nothing
                # would also satisfy a bare '"vision"' match
                grep -q -- '"encoder": "/x/strata-vision"' "$STRATA_HOME/strata-vis.json"
                # the vision block survives with vision_encoder = true (encoder shipped)

                # 5b. the same config, from a package that ships no encoder
                #     (argv[2] = false): the stale block points at a binary this
                #     install does not have, and the server would fail every model
                #     load trying to start it.
                patch false
                if grep -q -- '"vision"' "$STRATA_HOME/strata-vis.json"; then
                  echo "vision block kept although the package ships no encoder" >&2; exit 1
                fi

                # 6. null module tuning: the runtime owns the window, so --max-context
                #    and the rope flags must survive in "args" AND a hand-set
                #    --max-context in "user_args" must not be dropped (the script
                #    doesn't touch them at all).
                printf '{"args":["--max-context","4096","--rope-scaling","linear","--rope-scale","3"],"user_args":["--max-context","2048"]}' > "$STRATA_HOME/strata-null.json"
                patch true
                python3 -c '
                import json, sys
                cfg = json.load(open(sys.argv[1]))
                a = cfg["args"]
                assert a[a.index("--max-context") + 1] == "4096", a
                assert a[a.index("--rope-scaling") + 1] == "linear", a
                assert a[a.index("--rope-scale") + 1] == "3", a
                ua = cfg.get("user_args") or []
                assert ua[ua.index("--max-context") + 1] == "2048", ua
                ' "$STRATA_HOME/strata-null.json"

                # 6b. null kv tuning: the engine default stands - setup's flags stay
                #     in "args" AND a hand-set --kv-resident in "user_args" must not
                #     be dropped (the script doesn't touch them at all).
                printf '{"args":["--kv","int8","--kv-resident","32768"],"user_args":["--kv-resident","40960"]}' > "$STRATA_HOME/strata-kvnone.json"
                patch true
                python3 -c '
                import json, sys
                cfg = json.load(open(sys.argv[1]))
                a = cfg["args"]
                assert a[a.index("--kv") + 1] == "int8", a
                assert a[a.index("--kv-resident") + 1] == "32768", a
                ua = cfg.get("user_args") or []
                assert ua[ua.index("--kv-resident") + 1] == "40960", ua
                assert "args_written" not in cfg, cfg
                ' "$STRATA_HOME/strata-kvnone.json"

                # 6c. component migration: a config with a legacy store-path `exe`
                #     (from a Nix build before 0.2.16) must be migrated to
                #     `component:strata-engine` in one pass. Idempotent: no change
                #     on rerun.
                printf '{"exe":"/nix/store/abc123-strata-0.2.15/bin/strata","args":["--expert-cache","auto"]}' > "$STRATA_HOME/strata-migrate.json"
                patch true
                grep -q '"component:strata-engine"' "$STRATA_HOME/strata-migrate.json"
                grep -q '"exe":"/nix/store' "$STRATA_HOME/strata-migrate.json" && { echo "migration did not replace exe" >&2; exit 1; }

                # 6d. component migration idempotent: a second run must not change
                #     the file (mtime stays).
                m1=$(stat -c %Y "$STRATA_HOME/strata-migrate.json")
                sleep 1
                patch true
                m2=$(stat -c %Y "$STRATA_HOME/strata-migrate.json")
                [ "$m1" = "$m2" ] || { echo "migrated config rewritten on rerun" >&2; exit 1; }

                # 6e. the layout the package actually shipped up to 0.2.15: `exe`
                #     is an absolute path into $STRATA_HOME/engine, NOT a store path.
                #     Missing this case leaves a run config that names a binary the
                #     package removes, and every start fails with "server_exited".
                printf '{"exe":"%s/engine/strata","args":["--expert-cache","auto"]}' "$STRATA_HOME" > "$STRATA_HOME/strata-old-engine.json"
                patch true
                grep -q '"component:strata-engine"' "$STRATA_HOME/strata-old-engine.json" || {
                  echo "engine/ path not migrated" >&2; exit 1; }

                # 6f. the picture reader is never a component reference: a reference
                #     resolves to the ENGINE entrypoint, so the server would start
                #     the engine as the reader. It becomes the absolute path inside
                #     the installed component folder instead.
                printf '{"exe":"component:strata-engine","vision":{"exe":"%s/engine/strata-vision","mmproj":"/m.gguf"},"args":["--expert-cache","auto"]}' "$STRATA_HOME" > "$STRATA_HOME/strata-vis-migrate.json"
                patch true
                python3 - "$STRATA_HOME/strata-vis-migrate.json" "$XDG_DATA_HOME/strata/components/engine/0.1.64-linux-x86_64-cuda/strata-vision" <<'PYV'
                import json, sys
                cfg = json.load(open(sys.argv[1]))
                assert cfg["exe"] == "component:strata-engine", cfg["exe"]
                assert cfg["vision"]["exe"] == sys.argv[2], cfg["vision"]["exe"]
                PYV
                m1=$(stat -c %Y "$STRATA_HOME/strata-vis-migrate.json")
                sleep 1
                patch true
                m2=$(stat -c %Y "$STRATA_HOME/strata-vis-migrate.json")
                [ "$m1" = "$m2" ] || { echo "vision.exe rewrite not idempotent" >&2; exit 1; }

                # 6g. a run config of a MODEL-SHAPE engine (0.2.18: strata-hy4 for
                #     Tencent Hy4-Flash) is not this package's to rewrite: its engine
                #     has its own options, upstream's setup writes no --expert-cache
                #     for it, and the vision file is an argument, not a "vision"
                #     block. The file must come out byte-identical.
                printf '{"exe":"component:strata-hy4","args":["--native","/m/Hy4-Flash-SQ-64.strata","--engram","/m/Hy4-Flash-Engram-Q8.strata","--max-context","131072","--vision","/m/Hy4-Flash-Vision.strata","--vram-experts-gb","8.00","--ram-experts-gb","30.00"],"cwd":"/w","tokenizer":"/t","model_name":"hy4-flash-sq-64","arch":"hy4flash","drafting":"dfly2"}' > "$STRATA_HOME/strata-hy4-flash-sq-64.json"
                cp "$STRATA_HOME/strata-hy4-flash-sq-64.json" "$TMPDIR/hy4.before"
                patch true
                cmp -s "$TMPDIR/hy4.before" "$STRATA_HOME/strata-hy4-flash-sq-64.json" || {
                  echo "shape-engine config was rewritten" >&2; diff -u "$TMPDIR/hy4.before" "$STRATA_HOME/strata-hy4-flash-sq-64.json" >&2; exit 1; }


                # 6h. Qwen3.6-35B-A3B runs on the same engine binary but its own path
                #     (arch qwen35moe), which places experts with --expert-vram and
                #     calls anything else "not an option of this engine": no
                #     --expert-cache of ours. Its "vision" block is still ours (the
                #     same strata-vision reader), so it must survive with the encoder.
                printf '{"exe":"component:strata-engine","arch":"qwen35moe","args":["--native","/m/q.gguf","--max-context","32768","--mtp","2","--vision"],"vision":{"exe":"%s/engine/strata-vision","mmproj":"/m/mmproj-F16.gguf"}}' "$STRATA_HOME" > "$STRATA_HOME/strata-qwen36-ud-q4-k-xl.json"
                patch true
                python3 - "$STRATA_HOME/strata-qwen36-ud-q4-k-xl.json" "$XDG_DATA_HOME/strata/components/engine/0.1.64-linux-x86_64-cuda/strata-vision" <<'PYQ'
                import json, sys
                cfg = json.load(open(sys.argv[1]))
                assert "--expert-cache" not in cfg["args"], cfg["args"]
                assert cfg["args"][-1] == "--vision", cfg["args"]
                assert cfg["vision"]["exe"] == sys.argv[2], cfg["vision"]["exe"]
                PYQ
                python3 ${./packages/strata/config_patch.py} ${strataShare} false "$comp"
                if grep -q '"vision"' "$STRATA_HOME/strata-qwen36-ud-q4-k-xl.json"; then
                  echo "qwen36 vision block kept although the package ships no encoder" >&2; exit 1
                fi

                # 6i. --pool-workers is a per-host number. A count above what this
                #     machine can use well (the engine's plan: the fewer of threads-1
                #     and physical cores-1) comes from a bigger host, and is removed
                #     from "args" and "args_written" so the engine picks its own; a
                #     count that fits is kept untouched.
                printf '{"exe":"component:strata-engine","args":["--native","/m/a.gguf","--pool-workers","4000","--spec","4"],"args_written":["--native","/m/a.gguf","--pool-workers","4000","--spec","4"]}' > "$STRATA_HOME/strata-pw-big.json"
                printf '{"exe":"component:strata-engine","args":["--native","/m/b.gguf","--pool-workers","1","--spec","4"]}' > "$STRATA_HOME/strata-pw-ok.json"
                patch true
                python3 - "$STRATA_HOME/strata-pw-big.json" "$STRATA_HOME/strata-pw-ok.json" <<'PYP'
                import json, sys
                big, ok = (json.load(open(p)) for p in sys.argv[1:3])
                assert "--pool-workers" not in big["args"], big["args"]
                assert "--pool-workers" not in big["args_written"], big["args_written"]
                assert "--expert-cache" in big["args"], big["args"]          # the policy still applies
                assert ok["args"][ok["args"].index("--pool-workers") + 1] == "1", ok["args"]
                PYP

                # 7. last, because this file makes EVERY later run fail: an
                #    unreadable config is a hard failure, since this script is the
                #    enforcement point of the policy and must not fail open with
                #    stale settings.
                printf 'not json' > "$STRATA_HOME/strata-bad.json"
                if patch true; then
                  echo "invalid config did not fail" >&2; exit 1
                fi
                touch $out
              '';
        };

      # Everything lives in ONE packages.${system} attrset: flake outputs do not
      # merge repeated dynamic-attribute paths. The ArtCraft "Crafting Apps"
      # (packages/craft-apps) already come as an attrset, so they are spread in
      # alongside the individually listed packages.
      packages.${system} =
        # import (not callPackage): callPackage wraps the returned attrset with
        # lib.makeOverridable, which would add `override`/`overrideDerivation`
        # function attrs into the package set (and, in users/common-hm.nix,
        # leak into home.packages via builtins.attrValues).
        #
        # Generic derivation set for `nix build` / `nix-update`. Uses tarballs
        # with stdenvNoCC (no FHS sandbox, no CachyOS extras).
        (import ./packages/craft-apps { inherit pkgs; }) // {
          # Strata (packages/strata): CUDA inference engine for the sm_86 cards
          # (A3000, RTX 3060) + runtime wrappers; consumed via home-manager
          # (packages/strata/home.nix, `strata.enable`). This generic attribute
          # ships WITHOUT the strata-vision image encoder; the home-manager
          # deployment decides that with `strata.visionEncoder` (binary present,
          # launch asks). Whether a model serves images is a run-config answer;
          # serving them drops throughput from ~35 to ~22 tok/s.
          strata = pkgs.callPackage ./packages/strata { };
          # Orca (packages/orca): the released Electron AppImage wrapped as a
          # normal derivation (appimageTools.wrapType2). Consumed via home-manager
          # (packages/orca/home.nix) and also exposed here for `nix build .#orca`
          # / `nix-update`.
          orca = pkgs.callPackage ./packages/orca { };
          # SolidCraft (packages/solidcraft): open-source parametric 3D CAD,
          # packaged from the released AppImage (same wrapType2 pattern as
          # orca, plus the bundled CLI as bin/solidcraft-cli). Consumed
          # system-wide by apps/solidcraft.nix, which every host imports via
          # environments/family-host.nix; also exposed here for
          # `nix build .#solidcraft` / `nix-update`.
          solidcraft = pkgs.callPackage ./packages/solidcraft { };
          # BrowserOS neo (packages/browseros): agent-driven browser for AI
          # assistants, packaged from the upstream AppImage.
          browseros = pkgs.callPackage ./packages/browseros { };
          # opencode CLI + Desktop are in-tree pins that lead nixpkgs
          # (nixos-unstable carries the 2.x line at 2.5.0 at the 2026-12-13
          # pin, built from the monorepo source; the in-tree pins are 2.7.0,
          # from the npm registry / the released AppImage) and carry an `updateScript`,
          # so `nix-update opencode --flake --use-update-script` (likewise
          # `opencode-desktop`) bumps their version and hashes.
          opencode = unstablePkgs.callPackage ./packages/opencode2 { };
          opencode-desktop = unstablePkgs.callPackage ./packages/opencode-desktop { };
          # REA (packages/rea): npm-only MCP+CLI reverse-engineering toolkit,
          # built from the registry tarball on unstable's Node (matches the
          # overlay, so the installed users share this store path).
          rea = unstablePkgs.callPackage ./packages/rea { };
          # Freehand (microsoft/FreeHand): agent harness, CLI only — PyPI
          # sdist built with buildPythonPackage on unstable's python3
          # (stable's python3.pkgs.anthropic predates the >=1.13 floor).
          # Exposed here for `nix build .#freehand` / `nix-update` and via
          # the overlay.
          freehand = unstablePkgs.callPackage ./packages/freehand { };
          # Dial (packages/dial): local-first coding agent harness, wrapped
          # from upstream's static release tarball (not in nixpkgs). Exposed
          # here for `nix build .#dial` / `nix-update` and via the overlay.
          dial = unstablePkgs.callPackage ./packages/dial { };
          # Family desktop apps packaged from upstream AppImages (the
          # orca/solidcraft wrapType2 pattern; none is in nixpkgs or on
          # Flathub). Installed per user: aurral, ely-office, openwhispr and
          # yourflix via users/common-hm.nix (every family account), kudu via
          # the adults' profiles only. Exposed here for `nix build .#<name>`
          # and for updates.
          aurral = pkgs.callPackage ./packages/aurral { };
          ely-office = pkgs.callPackage ./packages/ely-office { };
          kudu = pkgs.callPackage ./packages/kudu { };
          openwhispr = pkgs.callPackage ./packages/openwhispr { };
          yourflix = pkgs.callPackage ./packages/yourflix { };
          # Microsoft Aptos font family; consumed via roles/fonts.nix and also
          # exposed here so `nix build .#aptos` works.
          aptos = pkgs.callPackage ./packages/aptos { };
          # r8712u (packages/r8712u): out-of-tree kernel module for the
          # RTL8191SU/RTL8188SU USB Wi-Fi dongles on server-nike (consumed by
          # hardware/usb-wifi.nix). Mainline removed the staging driver in
          # 6.12, so the pinned linux_6_12 kernel cannot provide it. Pinned to
          # linux_6_12 here only for `nix build .#r8712u`; the system builds
          # it against config.boot.kernelPackages instead.
          r8712u = pkgs.callPackage ./packages/r8712u {
            kernel = pkgs.linuxKernel.kernels.linux_6_12;
            kernelModuleMakeFlags = pkgs.linuxKernel.packages.linux_6_12.kernelModuleMakeFlags;
          };
          # gpu-unlock-firmware (packages/gpu-unlock/firmware.nix): GPU firmware
          # binaries extracted from NVIDIA 610.43.03 artifacts. Only the four
          # files needed by the GA10x family (GA104/6 = RTX 3060) are installed.
          gpu-unlock-firmware = pkgs.callPackage ./packages/gpu-unlock/firmware.nix { };
          # gpu-unlock-module (packages/gpu-unlock/module.nix): out-of-tree
          # kernel module for NVIDIA Ampere pre-driver tensor-core unlock.
          # Built against linux_6_12 here only for `nix build`; the system
          # builds it against config.boot.kernelPackages.kernel.
          gpu-unlock-module = pkgs.callPackage ./packages/gpu-unlock/module.nix {
            kernel = pkgs.linuxKernel.kernels.linux_6_12;
            kernelModuleMakeFlags = pkgs.linuxKernel.packages.linux_6_12.kernelModuleMakeFlags;
          };
        };

      nixosConfigurations =
        let
          # Default kernel: nixpkgs zen (BORE-ish interactive tuning); Hydra
          # builds it, so `nix flake update` is a download. The CachyOS LTO
          # kernels were dropped: their cache lagged each pin and could trigger
          # a multi-hour local LTO build. See git history to reintroduce.
          #
          # NVIDIA: the Ampere hosts (p16, server-nike) take BOTH kernel and
          # driver from nixpkgs-unstable's linux_zen set, so the newest zen
          # (7.3.x) pairs with a matching newer NVIDIA driver (595.112.07, open
          # kernel modules). Stable's 595.71.05 is too old to build against the
          # current zen. laptop-hera is Pascal, which the open modules do not
          # support, so it stays on XanMod + the proprietary legacy_580 branch.
          #
          # Home-manager + shared-module wiring common to every host.
          commonModules = [
            home-manager.nixosModules.home-manager
            agenix.nixosModules.default
            # Give every family account the AI-unstable pkgs overlay (opencode,
            # opencode-desktop, pi, herdr, jetbrains-toolbox, vscode,
            # hermes-agent, magpie, deepseek-harness): the adults and the kids
            # (users/ai-pkgs.nix keeps the account list). Added per host by
            # mkHost's `familyAccounts` (NOT here): the overlay seeds
            # home-manager per-user module args, so it must not reach hosts
            # without those home-manager users (nestor).
            # Inject the agenix home-manager module so home-manager users can
            # use `age.secrets` (nicky and aeiuno do, for the opencode provider
            # keys on standalone/CachyOS home-manager). Also added per host by
            # mkHost's `familyAccounts`, same reason: importing it into a user
            # that exists only as an _module.args target instantiates that
            # home-manager user, whose home.stateVersion nothing defines.
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              # Take over pre-existing unmanaged files (e.g. a plain ~/.zshrc
              # from zsh-newuser-install) instead of failing activation.
              home-manager.backupFileExtension = "backup";
            }
            # home-manager's per-user activation units (home-manager-<user>)
            # hardcode TimeoutStartSec=5m. The first Unsloth Studio install
            # (packages/unsloth-studio/home.nix) downloads a multi-GB torch +
            # Python + llama.cpp, so on a modest line the 5m budget is killed
            # mid-download; a retry on the next switch would resume from the
            # uv cache, but the headroom spares that first-switch failure.
            # 15m caps how long a wedged install can stall boot (these units
            # gate multi-user.target). mkForce: home-manager defines the unit
            # with plain (priority 1000) definitions.
            {
              systemd.services =
                pkgs.lib.mapAttrs
                  (_: _: {
                    serviceConfig = {
                      TimeoutStartSec = pkgs.lib.mkForce "15m";
                    };
                  })
                  (
                    pkgs.lib.genAttrs (map (u: "home-manager-${u}") [
                      "nicky"
                      "aeiuno"
                      "sven"
                      "aaron"
                    ]) (_: { })
                  );
            }
          ];

          # One host: its configuration module + any host-only modules, on top
          # of commonModules. `kernelPackages` defaults to the stable nixpkgs
          # zen kernel; p16 and desktop-leto override it to the unstable zen set
          # (their NVIDIA drivers are too new for the stable zen), hera to XanMod
          # for its Pascal + legacy driver, and server-nike overrides it inside
          # the host file (mkForce), because its NVIDIA driver must come from the
          # same evaluation as the kernel. When bumping any host's kernel, also
          # re-check the out-of-tree / in-tree module constraints pinned to it
          # (NVIDIA on the Ampere hosts - hardware/nvidia_ampere.nix; and
          # server-nike's r8712u USB Wi-Fi driver, out-of-tree because mainline
          # removed the staging driver in 6.12 - packages/r8712u +
          # hardware/usb-wifi.nix).
          #
          # `familyAccounts` (default: the four family accounts) adds the AI
          # overlay and the agenix home-manager injection for those accounts.
          # It must stay a build-time list, not a config read: both additions
          # seed home-manager per-user module args, and a config read there
          # closes the cycle (users/ai-pkgs.nix header). Hosts without family
          # home-manager users pass `familyAccounts = [ ]` (today: nestor) -
          # including the overlay there would instantiate home-manager users
          # whose `home.stateVersion` nothing defines and eval would fail.
          #
          # The overlay's inclusion guard is equality with the default set,
          # not mere non-emptiness: users/ai-pkgs.nix touches all four
          # accounts unconditionally (config reads there recurse - its
          # header), so a PARTIAL familyAccounts list would re-introduce
          # the failure for the missing accounts. Partial lists still get
          # the per-account agenix injections, safe for any account the
          # host actually defines.
          mkHost =
            let
              defaultFamilyAccounts = [
                "nicky"
                "aeiuno"
                "sven"
                "aaron"
              ];
            in
            {
              configModule,
              extraModules ? [ ],
              kernelPackages ? pkgs.linuxKernel.packages.linux_zen,
              familyAccounts ? defaultFamilyAccounts,
            }:
            nixpkgs.lib.nixosSystem {
              system = "x86_64-linux";
              specialArgs = { inherit aiOverlay; };
              modules = [
                configModule
              ]
              ++ extraModules
              ++ commonModules
              ++ [
                { boot.kernelPackages = kernelPackages; }
              ]
              ++ nixpkgs.lib.optional (familyAccounts == defaultFamilyAccounts) ./users/ai-pkgs.nix
              ++ nixpkgs.lib.optionals (builtins.elem "nicky" familyAccounts) [
                { home-manager.users.nicky.imports = [ agenix.homeManagerModules.default ]; }
              ]
              ++ nixpkgs.lib.optionals (builtins.elem "aeiuno" familyAccounts) [
                { home-manager.users.aeiuno.imports = [ agenix.homeManagerModules.default ]; }
              ];
            };
        in
        {
          # GTX 1050 Ti (proprietary modules).
          laptop-hera = mkHost {
            configModule = ./hosts/laptop-hera/laptop-hera-configuration.nix;
            kernelPackages = pkgs.linuxKernel.packages.linux_xanmod;
          };

          # generic ThinkPad base; a model-specific module (e.g. thinkpad/p16s)
          # may be added once confirmed via dmidecode.
          # RTX A3000 (open modules).
          laptop-p16 = mkHost {
            configModule = ./hosts/laptop-p16/laptop-p16-configuration.nix;
            extraModules = [ nixos-hardware.nixosModules.lenovo-thinkpad ];
            kernelPackages = unstablePkgs.linuxKernel.packages.linux_zen;
          };

          laptop-xps = mkHost {
            configModule = ./hosts/laptop-xps/laptop-xps-configuration.nix;
            extraModules = [ nixos-hardware.nixosModules.dell-xps-13-9360 ];
          };

          # Gigabyte GA-B85-HD3 (Socket 1150) + Intel Core i7-4771
          # + NVIDIA GeForce RTX 3050 6GB (open 620 modules) + 16 GB RAM.
          # Kernel and driver come from the unstable pin's linux_zen set, i.e.
          # from one evaluation: the newest driver in the stable pin (595.71.05)
          # does not compile against stable zen 7.3.4. Unlike server-nike this
          # host has no out-of-tree module forcing an older kernel.
          desktop-leto = mkHost {
            configModule = ./hosts/desktop-leto/desktop-leto-configuration.nix;
            kernelPackages = unstablePkgs.linuxKernel.packages.linux_zen;
          };

          # Dell Precision Tower 5810 (Xeon E5-2699C v4) + 2× RTX 3060 12GB.
          # Kernel and driver are chosen in the host file (linux_6_12 with its
          # own nvidia_x11): the newest zen kernel in the unstable set has no
          # driver built against it in the pinned stable nixpkgs, which is what
          # produced the module/userspace version mismatch.
          server-nike = mkHost {
            configModule = ./hosts/server-nike/server-nike-configuration.nix;
          };

          # NixOS guest on the Synology DS718+ (nestor): the fleet's
          # declarative services box. DSM keeps owning the storage; the guest
          # runs the LLM monitoring stack (services/monitoring/) so no
          # inference host spends RAM on it. Installed once via
          # nixos-anywhere - see hosts/nestor/README.md.
          nestor = mkHost {
            configModule = ./hosts/nestor/nestor-configuration.nix;
            # No family home-manager users on this guest (see mkHost's
            # familyAccounts): no AI overlay, no agenix HM injection.
            familyAccounts = [ ];
          };
        };
    };
}
