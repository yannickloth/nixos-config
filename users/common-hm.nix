{
  config,
  lib,
  pkgs,
  ...
}:
{
  imports = [
    ./shell-aliases.nix
    # The ArtCraft apps' font corpus: builds ~/.local/share/craft-fonts-corpus
    # (the curated font directory the craft-app wrappers put on
    # XDG_DATA_DIRS so the apps' bounded font-catalog scan lists the useful
    # system fonts instead of exhausting its budget in /usr/share/fonts).
    # See packages/craft-apps/default.nix "Font discovery" and the module
    # itself for the why and how.
    ./craft-fonts.nix
    # Per-user RetroArch glue (games/games.nix installs the app + baseline
    # system-wide): seeds the family Xbox 360 controller profile and
    # re-points RetroArch's writable dirs out of the read-only store.
    ../games/retroarch-hm.nix
    # Keeps the SolidCraft AppImage's per-user desktop self-integration off
    # (packages/solidcraft/home.nix), so a raw AppImage run cannot shadow the
    # system-wide menu entry.
    ../packages/solidcraft/home.nix
  ];

  # Whether to enable the shared developer-tools programs/services
  # (neovim, vscode, direnv, chromium, ssh, starship, etc.).
  # Nicky and aeiuno enable these; sven keeps a minimal environment.
  options.commonHm.enableDeveloperTools = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "Enable shared developer tools common to nicky and aeiuno.";
  };

  # Whether psd (browser profiles in RAM) should be active. Set by
  # roles/psd.nix; disabled on all hosts since 2026-12-15. When disabled, the
  # profile-sync-daemon package is not installed and profiles stay on disk.
  options.commonHm.enablePsd = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "Enable profile-sync-daemon (browser profiles in RAM). Disabled on all hosts since 2026-12-15 (see roles/psd.nix).";
  };

  # Host this home-manager config is built for. Used to gate host-specific
  # config (e.g. Unsloth on laptop-p16). Set by the standalone flake
  # (users/flake.nix, used on CachyOS) and by the NixOS host
  # (hosts/laptop-p16/laptop-p16.nix). config.networking.hostName is NOT
  # reachable inside home-manager modules, so this option is the mechanism.
  options.commonHm.hostName = lib.mkOption {
    type = lib.types.str;
    default = "";
    description = "Host this home-manager config is built for.";
  };

  # True when this config is built by the standalone flake (users/flake.nix,
  # used on CachyOS) rather than the NixOS host. CachyOS-specific behaviour
  # (host tuning in /etc, which no NixOS system module provides) must be gated
  # on it, so a future NixOS install of this laptop is unaffected. The NixOS
  # host never sets it, so it stays false there.
  options.commonHm.isCachyOS = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "True when built by the standalone CachyOS home-manager flake.";
  };

  # Where the shared syncthing tree is mounted. NixOS hosts get
  # services.syncthing's dataDir (/sync, root-owned, reached through the
  # syncthing group); CachyOS has no Syncthing system module, so the tree
  # lives directly in the home directory. The activation scripts below probe
  # this at run time and fall back to ~/sync, so the same module serves both.
  options.commonHm.syncDir = lib.mkOption {
    type = lib.types.str;
    default = "/sync";
    description = ''
      Absolute path of the shared syncthing data directory. When it does not
      exist at activation time, ~/sync is used instead.
    '';
  };

  # Path of the shared RetroArch library inside the sync tree. Shared by the
  # ~/roms symlink below and the user's RetroArch cfg (games/retroarch-hm.nix).
  # A string rather than a Nix path so activation can resolve it at run time.
  options.commonHm.romsSubdir = lib.mkOption {
    type = lib.types.str;
    default = "90-99 - Public stuff/roms";
    description = "Directory of the shared ROM library, relative to commonHm.syncDir.";
  };

  config = {
    home.stateVersion = "26.05";

    # shell-aliases.nix runs `eval "$(zoxide init zsh)"` unconditionally, so
    # zoxide must exist in every user's PATH. On NixOS hosts it also comes
    # from roles/system.nix; listing it here keeps the standalone
    # home-manager deployment (users/flake.nix, CachyOS hosts) working.
    #
    # The ArtCraft "Crafting Apps" (packages/craft-apps — PhotoCraft,
    # VectorCraft, FilmCraft, LightCraft, PdfCraft, EffectCraft, AniCraft,
    # DesignCraft, FigCraft, TextureCraft, MaterialCraft, WordCraft,
    # SoundCraft, DeckCraft, CADCraft, StencilCraft, GridCraft, Craft Anything) are installed for
    # all users. They are imported directly (not callPackage: that would wrap
    # the returned attrset with lib.makeOverridable and leak `override` /
    # `overrideDerivation` functions into home.packages below) so they land for
    # everyone regardless of whether the ai-unstable overlay is applied to this
    # user's pkgs; attrValues expands the attribute set into home.packages.
    # Their document-font catalogs see the system fonts through the corpus
    # built by craft-fonts.nix (see its header and packages/craft-apps'
    # "Font discovery" section).
    # Calculator trio for every user: `qalc` (units, currency, diff/solve/
    # factor, statistics, dates, number bases — no integration, that needs
    # maxima/sympy), `numbat` (dimension-checked science — unit errors are type
    # errors) and `bc` (POSIX arithmetic in scripts; ships `dc` too). The
    # harness rule is "compute, never in your head" (llm-harness-plugins
    # general-skills), so the engines must be on PATH for the agents running as
    # these users.
    # `qalc` comes from `libqalculate`. The `qalculate-qt`/`qalculate-gtk`
    # packages installed for the desktop (nicky-hm.nix, aeiuno-hm.nix) are the
    # GUIs: their output contains only `qalculate-qt`/`qalculate-gtk`, so
    # libqalculate sits in the closure but the CLI never reaches PATH.
    home.packages = [
      pkgs.zoxide
      pkgs.libqalculate
      pkgs.numbat
      pkgs.bc
    ]
    ++ builtins.attrValues (import ../packages/craft-apps { inherit pkgs; })
    # Family desktop apps for every account (asked 2026-12-31): Aurral
    # (self-hosted music app), Ely Office (offline office suite),
    # OpenWhispr (voice dictation) and YourFlix (local movie/TV library
    # browser). All four are upstream AppImages wrapped in-tree
    # (packages/<name>, the orca pattern): hash-pinned, no self-update from
    # the store. bleachbit and kudu are deliberately NOT in this list —
    # they are adults-only and live in the nicky/aeiuno home-manager files.
    ++ [
      (pkgs.callPackage ../packages/aurral { })
      (pkgs.callPackage ../packages/ely-office { })
      (pkgs.callPackage ../packages/openwhispr { })
      (pkgs.callPackage ../packages/yourflix { })
    ]
    # Ioskeley Mono, CachyOS only. roles/fonts.nix installs it system-wide via
    # the NixOS `fonts.packages` option, which does not exist here: the
    # standalone flake (users/flake.nix) builds only home-manager modules, so
    # that option never runs. Linking the faces into ~/.nix-profile/share/fonts
    # instead works because the CachyOS system fontconfig scans the XDG data
    # dirs. Gated on isCachyOS so the NixOS hosts do not install a second copy.
    # The user-level fontconfig module is NOT a usable lever here (see
    # sven-hm.nix: config.fonts.fontconfig.enable is false off-NixOS).
    #
    # Same six variants as roles/fonts.nix. The *-unhinted builds are left
    # out: they reuse both the file names and the family name of the hinted
    # ones, so buildEnv rejects the pair and fontconfig could not tell them
    # apart anyway.
    ++ lib.optionals config.commonHm.isCachyOS (
      with pkgs;
      [
        (callPackage ../packages/extra-fonts { })
        atkinson-hyperlegible
        cascadia-code
        cinzel
        dm-sans
        eb-garamond
        fira-mono
        fira-sans
        inter
        lato
        lexend
        libre-baskerville
        libre-franklin
        literata
        nerd-fonts.meslo-lg
        nunito-sans
        plus-jakarta-sans
        poppins
        public-sans
        recursive
        source-serif
        victor-mono
        work-sans
        zilla-slab
        ioskeley-mono.normal
        ioskeley-mono.normal-NL
        ioskeley-mono.normal-NF
        ioskeley-mono.normal-term
        ioskeley-mono.normal-NL-NF
        ioskeley-mono.normal-term-NF
      ]
    )
    # Prism Launcher (Minecraft), CachyOS only. The NixOS hosts install the
    # same package system-wide (games/games.nix), which every user already
    # sees; the standalone CachyOS deployment has no NixOS modules, so this
    # is the only place it can come from there. Gating on isCachyOS keeps the
    # NixOS hosts free of a second per-user copy. The shared launcher setup
    # (mod binaries, controller/GameMode support, Java runtimes) is in
    # packages/prismlauncher.
    ++ lib.optionals config.commonHm.isCachyOS [
      (pkgs.callPackage ../packages/prismlauncher { })
    ];

    # Let home-manager take over an existing plain ~/.zshrc (e.g. one created
    # by zsh-newuser-install); otherwise the zsh module's .zshrc would be a
    # clobber and never get written (leaving starship etc. inactive).
    # Note: the zsh module writes ~/.zshrc under the home-relative key
    # "./.zshrc" (dotDir defaults to the home directory), so force must be set
    # on that exact key to merge with it.
    home.file."./.zshrc" = lib.mkIf config.programs.zsh.enable {
      force = true;
    };

    # GTK apps on this machine rewrite their config files in place (a real
    # ~/.gtkrc-2.0 reappears after a switch), so home-manager would try to back
    # them up on every switch — and a leftover *.backup then blocks activation:
    # "Existing file '~/.gtkrc-2.0.backup' would be clobbered by backing up
    # '~/.gtkrc-2.0'". Overwrite without a backup, like ./.zshrc above.
    gtk.gtk2.force = true;
    # The gtk module only defines these xdg.configFile entries when gtk is
    # enabled (its condition is `gtk.enable && gtk.gtkN.enable`). Setting force
    # on an entry with no source/text fails eval for users without a gtk
    # profile (e.g. sven, aaron), so disable the entry under the same condition:
    # home-manager filters disabled files out before it reads their source.
    xdg.configFile."gtk-3.0/settings.ini" = {
      force = true;
      enable = config.gtk.enable && config.gtk.gtk3.enable;
    };
    xdg.configFile."gtk-4.0/settings.ini" = {
      force = true;
      enable = config.gtk.enable && config.gtk.gtk4.enable;
    };

    # Graphite (https://graphite.art): the node-based 2D graphics editor.
    # Upstream publishes no public Linux build to pin — the desktop release
    # candidates go out through their Discord only, the GitHub releases carry
    # no assets, and it is not on Flathub (all checked 2026-12-31) — so there
    # is nothing to package yet. This entry opens the official web app, which
    # runs fully client-side; the browser can install it as a PWA for the
    # desktop experience. Revisit when a stable desktop release or a Flathub
    # listing appears.
    #
    # Written as a file rather than through `xdg.desktopEntries`: that option
    # only lands when `xdg.enable` is set, and this module does not set it
    # (same reason as packages/strata/home.nix's strata-desktop entry).
    # Icon is a theme icon name — upstream's logo is not packaged anywhere
    # reachable, and a menu entry needs no bespoke icon to work.
    home.file.".local/share/applications/graphite.desktop".text = ''
      [Desktop Entry]
      Type=Application
      Name=Graphite
      GenericName=2D Graphics Editor
      Comment=Node-based 2D graphics editor (web app)
      Exec=xdg-open https://editor.graphite.art
      Icon=applications-graphics
      Categories=Graphics;2DGraphics;
      Terminal=false
    '';

    # ~/.ssh/config must be a real file owned by the user. ssh refuses one it does
    # not own ("Bad owner or permissions"), and home-manager can only deploy its
    # generated config as a symlink into /nix/store — where files are owned by
    # `nobody` on the CachyOS deployment, so every ssh invocation fails. (A NixOS
    # host keeps root-owned store files, which ssh does accept, but a real file
    # works there too and keeps one code path for both.)
    #
    # So home-manager's own deployment of the file is disabled and the same
    # generated content is installed as a real 0600 file at activation instead:
    # the content stays declared through programs.ssh (settings), only the
    # deployment step differs. `enable = false` is a plain boolean — `lib.mkIf
    # false` would drop the definition and leave the default `true` — and it is
    # harmless for sven/aaron, who have no ssh module and so no source to read
    # (home-manager filters disabled entries out before it reads one, like the
    # gtk entries above). It also keeps home-manager from ever moving a real
    # ~/.ssh/config aside to ~/.ssh/config.backup, so a hand-written config that
    # predates this stays where it is.
    home.file.".ssh/config".enable = false;
    # Gate on the same condition that produces the source (programs.ssh with
    # settings), not on the developer-tools flag: otherwise a user with ssh
    # enabled but without developer tools gets no ~/.ssh/config at all.
    home.activation.sshConfigRealFile =
      lib.mkIf (config.programs.ssh.enable && config.home.file.".ssh/config".source != null)
        (
          lib.hm.dag.entryAfter [ "writeBoundary" ] ''
            $DRY_RUN_CMD ${pkgs.coreutils}/bin/install -d -m 700 "$HOME/.ssh"
            # Never clobber a hand-written config: keep a backup when the file on
            # disk differs from the generated one.
            if [ -f "$HOME/.ssh/config" ] && [ ! -L "$HOME/.ssh/config" ] \
              && ! ${pkgs.diffutils}/bin/cmp -s ${
                config.home.file.".ssh/config".source
              } "$HOME/.ssh/config"; then
              $DRY_RUN_CMD ${pkgs.coreutils}/bin/mv -f "$HOME/.ssh/config" "$HOME/.ssh/config.bak"
              echo "sshConfigRealFile: existing ~/.ssh/config backed up to ~/.ssh/config.bak" >&2
            fi
            # install (not cp) replaces the destination with the wanted mode; the
            # source is home-manager's generated text file, which stays in the store.
            $DRY_RUN_CMD ${pkgs.coreutils}/bin/install -m 600 ${
              config.home.file.".ssh/config".source
            } "$HOME/.ssh/config"
          ''
        );

    # Standalone home-manager only (this CachyOS host): NixOS hosts get the key
    # from the system unit (services/ssh-user-keys.nix) at boot/switch, so HM
    # must not touch keys there. On CachyOS there is no system agenix, so decrypt
    # the identity with the machine's host key (root-only -> sudo; prompts once
    # for a password on first run) and install it. Existing keys are never
    # touched; no sudo -> a warning with the manual one-liner.
    home.activation.installFamilySshKey =
      lib.mkIf
        (
          config.commonHm.isCachyOS
          && builtins.elem config.home.username [
            "nicky"
            "aeiuno"
            "sven"
            "aaron"
          ]
        )
        (
          lib.hm.dag.entryAfter [ "writeBoundary" ] ''
            # Activation scripts run in a restricted environment: PATH only includes
            # coreutils, findutils, grep, sed, and systemd bins (no /usr/bin).
            export PATH="${pkgs.coreutils}/bin:${pkgs.systemd}/bin:${pkgs.gnugrep}/bin:${pkgs.diffutils}/bin:/usr/bin:/usr/sbin:$PATH"
            key="$HOME/.ssh/agenix_${config.home.username}"
            secret=${../secrets/ssh-user-${config.home.username}.key.age}
            if [ ! -f "$key" ]; then
              if [ -z "''${DRY_RUN_CMD:-}" ]; then
                ${pkgs.coreutils}/bin/mkdir -p -m 700 "$HOME/.ssh"
                # Plain sudo: prompts once for a password when wheel is passworded,
                # then caches the auth for 15 minutes. No tty -> sudo fails fast and
                # the warning below prints the manual command.
                if ( umask 077; sudo ${pkgs.age}/bin/age --decrypt \
                       -i /etc/ssh/ssh_host_ed25519_key "$secret" > "$key" ) \
                   && [ -s "$key" ]; then
                  ${pkgs.coreutils}/bin/chmod 600 "$key"
                  echo "installFamilySshKey: installed $key using the host key" >&2
                else
                  ${pkgs.coreutils}/bin/rm -f "$key"
                  echo "installFamilySshKey: could not decrypt $secret with the host key" >&2
                fi
              else
                echo "installFamilySshKey: $key missing; run once: sudo ${pkgs.age}/bin/age -d -i /etc/ssh/ssh_host_ed25519_key $secret > ~/.ssh/agenix_${config.home.username}" >&2
              fi
            fi
          ''
        );

    # Symlink ~/sync to the shared syncthing data directory (commonHm.syncDir,
    # /sync, created by the system services.syncthing module). Hosts without
    # that module (CachyOS) have no /sync: there ~/sync is a real directory and
    # is left alone.
    home.activation.linkSyncDir = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      syncRoot=${lib.escapeShellArg config.commonHm.syncDir}
      if [ -L "$HOME/sync" ]; then
        $DRY_RUN_CMD ${pkgs.coreutils}/bin/ln -sfn "$syncRoot" "$HOME/sync"
      elif [ -e "$HOME/sync" ]; then
        # A real directory here is a working tree, not a mistake: on hosts
        # without a system Syncthing dataDir (CachyOS, see commonHm.syncDir)
        # ~/sync IS the sync folder. Leave it alone.
        echo "note: $HOME/sync exists and is not a symlink; using it as the sync root" >&2
      elif [ -d "$syncRoot" ]; then
        $DRY_RUN_CMD ${pkgs.coreutils}/bin/ln -s "$syncRoot" "$HOME/sync"
      else
        echo "warning: $syncRoot does not exist; not creating ~/sync symlink" >&2
      fi
    '';

    # Symlink ~/roms to the shared RetroArch ROM library for every user. The
    # adults reach it through the syncthing group; the kids only have read +
    # traverse there (named ACLs in services/syncthing). RetroArch itself is
    # wired to the same path (games/retroarch-hm.nix), so this is purely a
    # file-manager convenience. Same guards as linkSyncDir: the synced folder
    # may not exist yet (fresh host before first sync), so warn and skip.
    home.activation.linkRomsDir = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      # Resolve the sync root the same way linkSyncDir does: the mount when it
      # exists, otherwise a real ~/sync (CachyOS has no system Syncthing).
      if [ -d ${lib.escapeShellArg config.commonHm.syncDir} ]; then
        syncRoot=${lib.escapeShellArg config.commonHm.syncDir}
      else
        syncRoot="$HOME/sync"
      fi
      roms="$syncRoot"/${lib.escapeShellArg config.commonHm.romsSubdir}
      if [ -L "$HOME/roms" ]; then
        $DRY_RUN_CMD ${pkgs.coreutils}/bin/ln -sfn "$roms" "$HOME/roms"
      elif [ -e "$HOME/roms" ]; then
        # A real directory/file here would be clobbered by `ln -sfn`, so leave
        # it alone.
        echo "warning: $HOME/roms exists and is not a symlink; leaving it alone" >&2
      elif [ -d "$roms" ]; then
        $DRY_RUN_CMD ${pkgs.coreutils}/bin/ln -s "$roms" "$HOME/roms"
      else
        echo "warning: $roms does not exist; not creating ~/roms symlink" >&2
      fi
    '';

    # Add ~/sync to Dolphin's Places panel (sidebar) for every user. The
    # bookmark file is managed by Dolphin itself, so never clobber it: create
    # it only when missing, and append the entry only when not already listed
    # (idempotent, keeps user-added bookmarks and custom actions).
    #
    # Path note: this nixpkgs build sets no Qt organization name, so KDE apps
    # use the org-less app-data dir ~/.local/share/<app> (verified live:
    # ark/klipper/kate/... all land there, and ~/.local/share/kdeorg/ does not
    # exist). The bookmarks file is INI, Version=4, entries N_name/N_url under
    # the [Urls] section.
    #
    # Multi-step file edits cannot be expressed with the $DRY_RUN_CMD prefix
    # (a prefixed redirect would still create/truncate the target), so the
    # whole block is skipped on dry runs.
    home.activation.dolphinSyncBookmark = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      if [ -z "''${DRY_RUN_CMD:-}" ]; then
        dolphin_data="$HOME/.local/share/dolphin"
        bookmarks="$dolphin_data/bookmarks"
        url="file://$HOME/sync"
        if [ ! -f "$bookmarks" ]; then
          ${pkgs.coreutils}/bin/mkdir -p "$dolphin_data"
          ${pkgs.coreutils}/bin/printf '[General]\nVersion=4\n\n[Urls]\n' > "$bookmarks"
        elif ! ${pkgs.gnugrep}/bin/grep -q '^\[Urls\]$' "$bookmarks"; then
          ${pkgs.coreutils}/bin/printf '\n[Urls]\n' >> "$bookmarks"
        fi
        if ! ${pkgs.gnugrep}/bin/grep -qF "_url=''${url}" "$bookmarks"; then
          # Next free index, counting the existing N_url entries.
          last=$(${pkgs.gnugrep}/bin/grep -oE '^[0-9]+_url=' "$bookmarks" | ${pkgs.coreutils}/bin/cut -d_ -f1 | ${pkgs.coreutils}/bin/sort -n | ${pkgs.coreutils}/bin/tail -n 1 || true)
          if [ -n "$last" ]; then n=$((last + 1)); else n=0; fi
          # Insert right after the [Urls] header, not at end of file: a
          # trailing [Actions] section (Dolphin custom actions) would swallow
          # the lines and they would not show up as bookmarks.
          ${pkgs.gawk}/bin/awk -v n="$n" -v url="$url" '
            { print }
            /^\[Urls\]$/ { print n "_name=Sync"; print n "_url=" url }
          ' "$bookmarks" > "$bookmarks.hm-new"
          ${pkgs.coreutils}/bin/mv "$bookmarks.hm-new" "$bookmarks"
        fi
      fi
    '';

    # British English by default for every user session. The OS/console locale
    # is already en_GB (roles/i18n/fr_BE.nix / /etc/locale.conf), but KDE
    # Plasma caches its own per-user language and formats in
    # ~/.config/plasma-localerc and can pin an old en_US choice that shadows
    # the system default. LANG is exported so shells/new processes pick up
    # British English too, while the fr_BE LC_* categories (time, numbers,
    # EUR, ...) keep coming from the system locale.
    home.sessionVariables = lib.mkMerge [
      { LANG = "en_GB.UTF-8"; }
      # zsh reads its locale before ~/.zshenv runs, so the LOCALE_ARCHIVE that
      # home-manager exports (in hm-session-vars.sh, sourced from .zshenv) lands
      # too late on CachyOS: nix's glibc then finds no locale archive and the
      # shell comes up in the C locale. There zsh measures starship's multibyte
      # prompt (the "❯" and git-branch glyphs) in bytes, and ALWAYS_LAST_PROMPT's
      # redraw lands ~2 columns off, so the first two characters of the command
      # look duplicated when Tab completion redraws the line. Assigning LC_CTYPE
      # to glibc's built-in C.UTF-8 (no archive needed) makes zsh re-read the
      # locale as UTF-8. CachyOS-only: NixOS ships its archive session-wide.
      (lib.mkIf config.commonHm.isCachyOS { LC_CTYPE = "C.UTF-8"; })
    ];

    xdg.configFile."plasma-localerc" = {
      force = true; # Plasma may have written a real file; HM installs a symlink.
      text = ''
        [Formats]
        LANG=en_GB.UTF-8

        [Translations]
        Language=en_GB
      '';
    };

    # Shared by all users
    services = {
      kdeconnect = {
        enable = true;
        indicator = true;
      };
      # psd (profiles in RAM) is enabled per-host via commonHm.enablePsd
      # (roles/psd.nix). Disabled on all hosts since 2026-12-15: profiles
      # stay on disk.
      psd = lib.mkIf config.commonHm.enablePsd {
        enable = true;
      };
    };

    programs = lib.mkMerge [
      {
        # The HM ssh module appends a `Host *` block of legacy default values
        # while enableDefaultConfig is on (its default). Every value in that
        # block equals OpenSSH's own built-in default, so switching it off does
        # not change how ssh behaves; it only drops the block from the
        # generated config and silences the module's evaluation warning. A
        # branch of its own, not part of the family settings below: the module
        # warns for every profile that imports it, including users who get no
        # ssh settings there.
        ssh.enableDefaultConfig = false;
      }
      {
        # Shared by all users
        zsh = {
          enable = true;
          enableCompletion = true;
          autosuggestion.enable = true;
          syntaxHighlighting.enable = true;
          historySubstringSearch.enable = true;
          history = {
            size = 10000;
            save = 20000;
            ignoreAllDups = true;
            ignoreSpace = true;
          };
        };
        command-not-found.enable = true;
        # Client side of the family identities: the key installed by
        # services/ssh-user-keys.nix is ~/.ssh/agenix_<user>, not the default
        # id_ed25519 (which may be a personal key, e.g. nicky's GitHub
        # identity). Point ssh at it for the family hosts.
        ssh =
          lib.mkIf
            (builtins.elem config.home.username [
              "nicky"
              "aeiuno"
              "sven"
              "aaron"
            ])
            {
              enable = true;
              settings = {
                "laptop-hera laptop-p16 laptop-xps nestor server-nike" = {
                  IdentityFile = [ "~/.ssh/agenix_${config.home.username}" ];
                };
              };
            };
      }
      # Shared developer tools (nicky + aeiuno)
      (lib.mkIf config.commonHm.enableDeveloperTools {
        direnv = {
          enable = true;
          enableZshIntegration = true;
          nix-direnv.enable = true;
        };
        chromium = {
          enable = true;
          commandLineArgs = [
            "--enable-features=VaapiVideoDecodeLinuxGL"
            "--ignore-gpu-blocklist"
            "--enable-zero-copy"
          ];
        };
        gitui = {
          enable = true;
        };
        man.enable = true;
        neovim = {
          coc = {
            # code completion
            enable = true;
          };
          enable = true;
          withPython3 = false; # use cached neovim; avoid building a wrapped python3 provider
          withRuby = false; # use cached neovim; avoid building a wrapped ruby provider
          plugins = with pkgs.vimPlugins; [
            vim-airline
            vim-nix
            {
              plugin = vim-startify;
              config = "let g:startify_change_to_vcs_root = 0";
              type = "viml";
            }
            YankRing-vim
          ];
          extraConfig = ''
            set mouse=a
          '';
          viAlias = true;
          vimAlias = true;
        };
        starship = {
          enable = true;
          enableZshIntegration = true;
          # Prompt line 1: the usual modules, then how long the last command
          # took and the time it ended (`took 26s at 09:37:12`); line 2: the
          # prompt character. The format below is the expansion of Starship's
          # default `$all` with `$time` moved before `$line_break`, so the end
          # time prints next to the duration instead of on the prompt-character
          # line. `min_time = 0` shows the duration for every command, not only
          # commands over 2 seconds. Note: because the format is written out in
          # full, a newly added Starship module does not appear by itself — add
          # its `$module` placeholder to the format string.
          settings = {
            format = "$username$hostname$localip$shlvl$singularity$kubernetes$nats$directory$vcsh$fossil_branch$fossil_metrics$git_branch$git_commit$git_state$git_metrics$git_status$hg_branch$hg_state$pijul_channel$docker_context$package$bun$c$cmake$cobol$cpp$daml$dart$deno$dotnet$elixir$elm$erlang$fennel$fortran$gleam$golang$gradle$haskell$haxe$helm$java$julia$kotlin$lua$maven$mojo$nim$nodejs$ocaml$odin$opa$perl$php$pulumi$purescript$python$quarto$raku$rlang$red$ruby$rust$scala$solidity$swift$terraform$typst$vlang$vagrant$xmake$zig$buf$guix_shell$nix_shell$conda$pixi$meson$spack$memory_usage$aws$gcloud$openstack$azure$direnv$env_var$mise$crystal$custom$sudo$cmd_duration$time$line_break$jobs$battery$status$container$netns$os$shell$character";
            cmd_duration.min_time = 0;
            time.disabled = false;
          };
        };
        tmux = {
          enable = true;
          mouse = true;
          clock24 = true;
          escapeTime = 0;
          keyMode = "vi";
          historyLimit = 10000;
          baseIndex = 1;
          sensibleOnTop = true;
          secureSocket = true;
          extraConfig = ''
            set -g renumber-windows on
            set -g focus-events on
            set -as terminal-overrides ',xterm-256color:RGB'
          '';
        };
        vscode = {
          enable = true;
          mutableExtensionsDir = true;
          profiles = {
            default = {
              enableExtensionUpdateCheck = true;
              enableUpdateCheck = true;
              userSettings = { };
            };
          };
        };
      })
    ];
  };
}
