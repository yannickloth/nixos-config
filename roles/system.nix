# Common system configuration shared by all hosts.
# Imported from each host's <host>-configuration.nix.
# Host-specific packages live in the host configuration files.

{ config, pkgs, lib, ... }:

let
  # Master PDF Editor, packaged in-tree (packages/masterpdfeditor): fixed vendor
  # version + a Qt/XCB launcher wrapper. Disabled per-host via
  # `system.masterPdfEditor.enable = false`.
  masterPdfEditor = pkgs.callPackage ../packages/masterpdfeditor { };
in {
  imports = [
    ../services/ananicy.nix
    ../services/tailscale.nix
  ];

  options.system.masterPdfEditor = {
    enable = lib.mkEnableOption "the Master PDF Editor" // { default = true; };
  };

  config = {
    # Allow unfree packages
    nixpkgs.config.allowUnfree = true;
    # Some nixpkgs packages are marked meta.insecure/EOL and refuse to install
    # unless explicitly listed here.
    # NOTE: `nixpkgs.config.permittedInsecurePackages` does NOT merge across
    # modules — the last definition silently wins. Keep ALL entries here;
    # do not set the option elsewhere (electron: xps, dotnet: naps2/scanning).
    nixpkgs.config.permittedInsecurePackages = [
      "electron-36.9.5"
      "dotnet-sdk-6.0.428"
      # electron-42.11.18 (added 2026-11-02): podman-desktop uses the
      # electron_42 package, which the nixpkgs snapshot from the 2026-10-31
      # flake.lock refresh now marks EOL (meta.insecure "Electron version
      # 42.11.18 is EOL"). The version did not change (electron_42 =
      # 42.11.18 in both the old and the new pin) — only the EOL annotation
      # is new. Revisit when podman-desktop bumps electron_42 (or upstream
      # ends the package's own EOL status).
      "electron-42.11.18"
      # cloud-hypervisor-53.1 (added 2026-12-18): the nixpkgs libvirtd module
      # unconditionally adds pkgs.cloud-hypervisor to systemd.services.virtchd.path
      # (nixpkgs nixos/modules/virtualisation/libvirtd.nix:573-575), and the
      # 2026-12-16 nixpkgs snapshot marks 53.1 insecure (GHSA-v7p5-939x-236r,
      # guest-triggered QCOW2 metadata corruption). No host here uses
      # cloud-hypervisor VMs; the package is only in the unused unit's path.
      "cloud-hypervisor-53.1"
    ];
    home-manager.useGlobalPkgs = true; # with this, HomeManager will use the same pkgs config as nixos, amongst others the same value for config.allowUnfree

    # Display colour management: LightCraft reads its display ICC profile from
    # colord (org.freedesktop.ColorManager on the system bus) and falls back to
    # plain sRGB previews without it (docs/display-profiles.md). No host has
    # profiles assigned yet, so this changes nothing until one is assigned in
    # the desktop's colour settings — it puts the plumbing in place fleet-wide.
    services.colord.enable = true;

    environment.systemPackages = with pkgs; [
      micro #vim -> use neovim instead, with home manager # Do not forget to add an editor to edit configuration.nix! The Nano editor is also installed by default.
      wget
      bash
      kmod
      nixpkgs-fmt

      ### general purpose command-line tools
      age # simple, modern file encryption (rage is available in the dev shell)
      binutils
      bottom
      cht-sh # command-line cheat sheet
      fastfetch # system information summary
      #fcp # Significantly faster alternative to the classic Unix cp(1) command
      fd # finder
      fzf # fuzzy finder (Ctrl-R history search, Ctrl-T file pick, Alt-C cd)
      fzy # fuzzy finder
      zoxide # smart `z` cd: jump to frequently-visited directories
      hex # color hexdump
      inotify-tools # inotify-tools is a C library and a set of command-line programs for Linux providing a simple interface to inotify.
      iw # Wireless interface config tool using nl80211.
      jq # JSON processor
      # ripgrep-all # ripgrep also file contents
      restic # fast, secure backup program
      rm-improved
      trash-cli # move files to the freedesktop trash (same trash as Dolphin/KDE)
      unzip
      yq-go # YAML/XML/TOML processor
      nix-output-monitor # pretty rebuild monitor (`nom build`); also in dev shell
      ###

      ### for hardware info
      clinfo
      dmidecode
      lm_sensors # CPU/temperature sensor readings (`sensors`)
      mesa-demos
      nvme-cli # NVMe SSD health and management (`nvme smart-log`)
      pciutils
      powertop # power consumption analysis (`powertop`); auto-tune intentionally not enabled
      s-tui # terminal UI for CPU temp/frequency/power monitoring
      smartmontools # disk/SSD health via SMART (`smartctl -a /dev/sda`)
      stress-ng # system stress testing (paired with s-tui for thermals)
      usbutils
      vulkan-tools
      wayland-utils
      ###

      direnv # for lorri
      nix-direnv # for direnv
      distrobox
      eid-mw
      fuse3
      fuseiso
      #geogebra
      #geogebra6
      #gitFull
      gparted
      htop
      killall
      # kdePackages.kig
      kdePackages.kfind
      mpv
      nixd # Nix language server
      nixdoc # Generate documentation for Nix functions
      ocrmypdf
      p7zip # A new p7zip fork with additional codecs and improvements
      pandoc
      qpwgraph # PipeWire graph manager
      shellcheck # Shell script analysis tool
      smplayer
      usbutils
      virt-manager
      virtiofsd
    ] ++ lib.optional config.system.masterPdfEditor.enable masterPdfEditor
    ++ [
      #     (softmaker-office.override {
      #       officeVersion = {
      # #         # 2018
      # #         edition = "2018";
      # #         version = "982";
      # #         hash = "sha256-A45q/irWxKTLszyd7Rv56WeqkwHtWg4zY9YVxqA/KmQ=";
      #         # 2021
      #         edition = "2021";
      #         version = "1064";
      #         hash = "sha256-UyA/Bl4K9lsvZsDsPPiy31unBnxOG8PVFH/qisQ85NM=";
      #       };
      #     })
      # (pkgs.callPackage ./packages/applications/office/softmaker/softmaker_office.nix {
      #   officeVersion = {
      #     edition = "2024";
      #     version = "1204";
      #     hash = "sha256-E58yjlrFe9uFiWY0nXoncIxDgvwXD+REfmmdSZvgTTU=";
      #   };
      # })
      # (pkgs.callPackage ../packages/applications/office/softmaker/softmaker_office.nix {
      #   officeVersion = {
      #     edition = "2024";
      #     version = "1222";
      #     hash = "sha256-eyYBK5ZxPcBakOvXUQZIU2aftyH6PXh/rtqC/1BJhg4=";
      #   };
      # })
      xdg-utils

      ### Networking tools
      dig
      kdePackages.krdc # KDE Remote Desktop Client (RDP, VNC, etc.) — lets every host remote into any other
      firewalld
      firewalld-gui
      inetutils # for ping6
      netcat-gnu

      ### LibreOffice
      # No system-wide libreoffice here: nicky/aeiuno get it via home-manager,
      # sven/aaron get the flatpak (org.libreoffice.LibreOffice) so malcontent
      # can gate it. A system-wide copy showed up alongside the flatpak.
      #libreoffice-qt
      #libreoffice-fresh
      hunspell
      hunspellDicts.nl_nl
      hunspellDicts.fr-moderne
      hunspellDicts.es-es
      hunspellDicts.en-us
      hunspellDicts.en_GB-large
      hunspellDicts.de-de
      ###

      # WordCraft's Read Aloud (Review › Speech): the espeak-ng speech
      # synthesizer it looks for first (strings in wordcraft.bin name
      # espeak-ng, then espeak, then Speech Dispatcher). Nothing else in the
      # fleet uses it; the voices it ships are the feature's only dependency.
      espeak-ng

      # Craft Anything's optional analysis engines: the app scans the PATH for
      # these by name and lists each in `craft-anything-cli doctor` /
      # `engines-list` ("second opinion" toolsets — disassembly, tracing,
      # firmware carving, packet captures, radio). Fleet-wide so every host's
      # Craft Anything sees the same set. Ghidra, jadx, apktool and vineflower
      # are deliberately NOT here: the app downloads its own pinned builds
      # into ~/.config/craft-anything/engines at first use (engines_install).
      # unblob (firmware unpacking) is left out for now: its 26.3.30 build
      # fails one of its own tests on this nixpkgs snapshot
      # (test_extractall_ignores_gnu_timestamp_prefix vs Python 3.13's
      # tarfile, 1039/1040 pass), which broke the whole system build on
      # 2026-12-23. Re-add it when the snapshot carries a fixed build.
      frida-tools
      gdb
      lldb
      mitmproxy
      binwalk
      ilspycmd
      tshark
      rizin
      rtl_433

      ### for Tresorit distrobox:
      fusePackages.fuse_2
      libxcb
      libX11
      libXext
      libXfixes
      libXrandr
      xcbutil
      xcbutilimage
      xcbutilkeysyms
      xcbutilrenderutil
      xcbutilwm
      libGL
      libGLU
      libxkbcommon
      patchelf
      ###
    ];

    environment.sessionVariables = {
      MOZ_USE_XINPUT2 = "1"; # Makes Firefox use xinput2. This improves touchscreen support, enables additional touchpad gestures and enables smooth scrolling as opposed to the stepped scrolling that Firefox has by default.
    };

    programs = {
      bash = {
        completion.enable = true;
        #      interactiveShellInit= ''
        #        eval "$(direnv hook bash)"
        #      '';
      };
      command-not-found.enable = true; # Whether interactive shells should show which Nix package (if any) provides a missing command.
      firefox = {
        enable = true;
        policies = {
          # Pre-98 behavior: opened files go to a temp dir; Downloads only on explicit save.
          StartDownloadsInTempDirectory = true;
        };
        languagePacks = [
          "de"
          "en-GB"
          "fr"
        ];
        nativeMessagingHosts.packages = [
          pkgs.web-eid-app
        ];
        # package=pkgs.librewolf;
      };
      nano = {
        nanorc = ''
          set autoindent
          set historylog
          set indicator
          set linenumbers
          set mouse
          set nowrap
          set tabstospaces
          set tabsize 2
        '';
      };
      partition-manager.enable = true; # Whether to enable KDE Partition Manager.
    };

    services = {
      # Firmware update daemon (`fwupdmgr refresh && fwupdmgr update`);
      # KDE Plasma surfaces it in Discover's updates view.
      fwupd.enable = true;
      # SMART monitoring daemon: watches disk health and logs/alerts on
      # degradation. Complements the `smartmontools` package (smartctl).
      smartd.enable = true;
    };

    xdg.portal = {
      enable = true; # Whether to enable xdg desktop integration.
      #     extraPortals = [
      #       pkgs.xdg-desktop-portal-gtk
      #       pkgs.xdg-desktop-portal-wlr
      #     ];
      xdgOpenUsePortal = true; # Sets environment variable NIXOS_XDG_OPEN_USE_PORTAL to 1 This will make xdg-open use the portal to open programs, which resolves bugs involving programs opening inside FHS envs or with unexpected env vars set from wrappers. See #160923 for more info.
    };
  };
}
