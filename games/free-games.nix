{
  config,
  lib,
  pkgs,
  ...
}:

with lib;
let
  cfg = config.roles.free-games;

  # The games this module installs. Every one is free software, in the pinned
  # nixpkgs, and native Linux - no Steam license, no Proton prefix, no per-user
  # library. Each player runs their own copy, so two accounts on two hosts play
  # together (same map, allies or against) with zero licenses.
  gamePackages = with pkgs; [
    # 0 A.D. - RTS, the closest free match to Age of Empires. `zeroad` is a
    # buildEnv of zeroad-unwrapped + zeroad-data with ZEROAD_ROOTDIR set
    # (pkgs/by-name/ze/zeroad/package.nix), so it is the runnable attr.
    # COST, measured: zeroad-unwrapped.meta.hydraPlatforms = [] - the public
    # cache has no binary, so `nix build` reports "these 3 derivations will be
    # built" on this pin, and zeroad-data fetches 0ad-<version>-unix-data.tar.xz
    # from releases.wildfiregames.com during that build. Build it once on
    # desktop-leto; the fleet's nix-serve peer cache (roles/nix.nix) then serves
    # it to the laptops.
    zeroad
    # OpenRA - Red Alert / Tiberian Dawn / Dune 2000 engine. In this pin
    # `openra` is ONLY the engine: pkgs/games/openra/default.nix exposes
    # engines.{release,bleed} and no mod packages. The binaries are the
    # shortcuts the build creates for the three supported mods
    # (install_linux_shortcuts ... cnc d2k ra in pkgs/games/openra/build-engine.nix) -
    # measured in the built output: openra-ra (meta.mainProgram), openra-cnc,
    # openra-d2k, plus a headless openra-{ra,cnc,d2k}-server each, and the
    # desktop files openra-{ra,cnc,d2k}.desktop. There is no openra-editor
    # binary in this build.
    # The original game content is not redistributable, so it is NOT in the
    # package: the engine installs the freeware assets on first run, per user,
    # into ~/.local/share/openra - that first launch needs internet, and a LAN
    # game after that does not.
    openra
    # Warzone 2100 - RTS with a LAN/online lobby.
    warzone2100
    # FreeCiv - Civ-style, turn-based. The attr builds the gtk client AND the
    # server: pkgs/by-name/fr/freeciv/package.nix defaults gtkClient = true and
    # server = true. Measured in the built output: freeciv-gtk3.22 (client),
    # freeciv-server (host), freeciv-mp-gtk3 (server/lobby browser), and three
    # desktop files.
    freeciv
    # Battle for Wesnoth - turn-based, LAN and online multiplayer. Measured in
    # the built output: bin/wesnoth AND bin/wesnothd, so the LAN server binary
    # ships in this same package - hosting a LAN game needs no service and no
    # second package. Desktop file org.wesnoth.Wesnoth.desktop.
    # Discovery caveat, read from the pinned build inputs: wesnoth is built
    # without avahi, so the client's "Connected to LAN" auto-discovery lists
    # nothing here. The join path is Multiplayer -> Direct Connect, host = the
    # hosting account's LAN (or Tailscale) address, port 15000.
    wesnoth
    # MegaGlest is NOT installed: owner's decision 2026-12-22.
  ];

  # Ports a player needs OPEN when they HOST a game. A player who JOINS needs
  # none: the pinned firewall's input chain accepts `established` (the ct state
  # vmap in nixos/modules/services/networking/firewall-nftables.nix), so the
  # joiner's replies ride its own outbound connection.
  #
  # Provenance: every port below has a source line, verified in this session.
  # The FIRST VERSION of this list used remembered defaults and was wrong on
  # four of five games - 8088, 12321, 10500, 21220 and 24000 open nothing the
  # pinned games listen on. Do not "restore" those numbers.
  #  - 20595/udp  0 A.D. - upstream manual, tag A26,
  #    binaries/data/mods/public/gui/manual/intro.txt:23: "The game uses UDP
  #    port 20595, so the host must configure their NAT/firewall/etc. to allow
  #    this". Agrees with the UPnP mapping in source/network/NetServer.cpp
  #    (protocall = "UDP"). The game is UDP-only; 8088 is not a 0 A.D. port.
  #  -  1234/tcp  OpenRA - OpenRA.Game/Settings.cs at tag release-20250330:
  #    ServerSettings.ListenPort = 1234; Network/Connection.cs uses TcpClient,
  #    so hosting is TCP ("Does OpenRA need UDP ports? No." - upstream FAQS).
  #    UDP 12321 (NAT introduction) and 10500 (mumble plugin) are not LAN
  #    hosting ports and are NOT opened.
  #  -  2100/tcp  Warzone 2100 - doc/hosting/DedicatedHost.md: "--gameport ...
  #    By default it will try to run on port 2100", "check that your firewall
  #    is accepting incoming TCP connections on the given port", nftables
  #    example `tcp dport { 2100-2105 }`. Concurrent games on one host need
  #    distinct ports - add 2101, 2102, ... here when that happens.
  #  -  5556/tcp  FreeCiv - man6/freeciv-server.6 shipped by the pinned
  #    package: "-p ... the TCP port number ... the default of 5556 decimal".
  #  -  4555/udp  FreeCiv LAN server list - server/sernet.h at tag R3_2_6:
  #    "#define SERVER_LAN_PORT 4555"; 4556 (SERVER_LAN_PORT + 1, sernet.c) is
  #    the NAT/detection port. Without these the client's LAN server list
  #    stays empty and joining is "Connect to Server" by address + port 5556.
  #  - 15000/tcp  Wesnoth - doc/man/wesnothd.6 at tag 1.18.7: "binds the
  #    server to the specified port. If no port is specified, port 15000 will
  #    be used". TCP; no Wesnoth UDP use is documented, so UDP 15000 is not
  #    opened.
  # The pinned wesnoth build has no avahi in its buildInputs, so the client's
  # "Connected to LAN" auto-discovery lists nothing here - join by Direct
  # Connect, host = the hosting account's LAN/Tailscale address, port 15000.
  lanGamePorts = {
    tcp = [
      "1234" # OpenRA (Settings.cs ListenPort at release-20250330)
      "2100" # Warzone 2100 (--gameport default)
      "5556" # FreeCiv (freeciv-server.6 default)
      "15000" # Wesnoth (wesnothd.6 default)
    ];
    udp = [
      "20595" # 0 A.D. (vendored manual, tag A26)
      "4555" # FreeCiv LAN announce (SERVER_LAN_PORT, tag R3_2_6)
      "4556" # FreeCiv LAN NAT/detection (SERVER_LAN_PORT + 1)
    ];
  };

  # AppArmor confines the kids' native game binaries with `deny network,`
  # (security/apparmor.nix). A confined game cannot host or join a LAN match,
  # so these network games must stay out of that list. This assertion turns
  # that rule into a build-time gate. The pattern covers both name shapes the
  # repo's generator produces - the package prefix (kid-zeroad-...) and the
  # binary prefix, because the 0 A.D. binary is `0ad`, not `zeroad`
  # (security/apparmor.nix builds `kid-${pkg}-${bin}`).
  kidProfileConflicts = builtins.filter (
    n: builtins.match "kid-(0ad|zeroad|openra|warzone2100|freeciv|wesnoth|pyrogenesis)(-.*)?" n != null
  ) (builtins.attrNames config.security.apparmor.policies);
in
{
  options.roles.free-games = {
    enable = mkEnableOption ''
      free native Linux strategy games (0 A.D., OpenRA, Warzone 2100, FreeCiv,
      Battle for Wesnoth), installed system-wide so every account on the host -
      adults and kids alike - can launch them and play each other on one LAN
      map with no game license
    '';

    packages = mkOption {
      type = types.listOf types.package;
      default = gamePackages;
      defaultText = literalExpression "[ zeroad openra warzone2100 freeciv wesnoth ]";
      description = "The free game set to install system-wide.";
    };

    lanHostPorts = mkOption {
      type = types.submodule {
        options = {
          tcp = mkOption {
            type = types.listOf types.str;
            default = lanGamePorts.tcp;
            description = "TCP ports opened for hosting, from private ranges only.";
          };
          udp = mkOption {
            type = types.listOf types.str;
            default = lanGamePorts.udp;
            description = "UDP ports opened for hosting, from private ranges only.";
          };
        };
      };
      default = lanGamePorts;
      description = ''
        Ports to accept for LAN/VPN hosting of these games. Scope is the
        private ranges (LAN, Tailscale CGNAT) via lib.privateNetRules, never
        every interface - the same rule games/steam.nix applies to Steam.
      '';
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        # The scoped rules go through networking.firewall.extraInputRules, which
        # the nftables backend splices into input-allow. That path needs the
        # firewall on AND the nftables backend: the module emits rules only under
        # `cfg.enable && cfg.backend == "nftables"` (firewall-nftables.nix), and
        # backend follows networking.nftables.enable only by default
        # (firewall.nix), so assert on all three.
        assertion =
          config.networking.nftables.enable
          && config.networking.firewall.enable
          && (config.networking.firewall.backend == "nftables");
        message = ''
          games/free-games.nix: the scoped game-port rules need
          networking.nftables.enable, networking.firewall.enable and
          networking.firewall.backend = "nftables", or the hosting ports are
          silently not opened.
        '';
      }
      {
        assertion = kidProfileConflicts == [ ];
        message = ''
          games/free-games.nix: ${toString kidProfileConflicts} is an AppArmor
          kid profile over a free-game binary. Those profiles carry
          `deny network,` (security/apparmor.nix), which breaks LAN play -
          remove the profile, do not add these games to the kid confinement list.
        '';
      }
    ];

    # System-wide, not per-user: environment.systemPackages reaches every Linux
    # account on the host, and the desktop entries come with it. Two gates do
    # NOT filter these games for the kid accounts, by design:
    #   - the malcontent app allowlist enforces flatpak app ids only
    #     (services/malcontent.nix), and
    #   - the AppArmor confinement list names specific offline game binaries
    #     (security/apparmor.nix).
    # What still gates a kid: the malcontent session window (06:00-24:00 local,
    # services/malcontent.nix) and pam_malcontent at login.
    #
    # Menu entries make "every account can launch them" checkable. Desktop files
    # per game, provenance marked: (m) = read from the built output of this pin,
    # (s) = read from the pinned package source (zeroad has no binary to read -
    # its meta.hydraPlatforms is [], so it builds from source).
    #   0 A.D.    0ad.desktop, 0ad.png                        (s) zeroad-unwrapped installPhase
    #   OpenRA    openra-{ra,cnc,d2k}.desktop                  (m)
    #   Warzone   net.wz2100.warzone2100.desktop               (m)
    #   FreeCiv   org.freeciv.{gtk322,gtk3.mp,server}.desktop  (m)
    #   Wesnoth   org.wesnoth.Wesnoth.desktop                  (m)
    # After a switch they sit under /run/current-system/sw/share/applications,
    # which is on every account's XDG_DATA_DIRS - the kid accounts included.
    # Delivery scope, measured by nix eval: enable = true for desktop-leto,
    # laptop-xps, laptop-hera and laptop-p16; server-nike (it imports
    # environments/family-host.nix, not family-laptop.nix) is false and its
    # systemPackages carry none of the five.
    # The p16 `true` is on paper only: that machine runs CachyOS + standalone
    # home-manager (hosts/laptop-p16/cachyos/README.md: "the NixOS system
    # modules do not apply here"), so hosts/laptop-p16/laptop-p16.nix never
    # reaches the running system, and its nix-serve peer/substituter is
    # commented out (roles/nix.nix). To put these games on the physical p16,
    # install them from the standalone home-manager side (users/flake.nix),
    # not from this module.
    environment.systemPackages = cfg.packages;

    networking.firewall.extraInputRules = (import ../lib).privateNetRules {
      tcp = cfg.lanHostPorts.tcp;
      udp = cfg.lanHostPorts.udp;
    };
  };
}
