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
  # library, nothing to buy. Each player runs their own copy, so two accounts
  # on two hosts play together (same map, allies or against) with no license at
  # all. One first-run caveat, not a license: OpenRA ships the engine only, and
  # its original game content is free of charge but not redistributable, so the
  # first launch per user downloads it (see the openra note below).
  gamePackages = with pkgs; [
    # 0 A.D. - RTS, the closest free match to Age of Empires. `zeroad` is a
    # buildEnv of zeroad-unwrapped + zeroad-data with ZEROAD_ROOTDIR set
    # (pkgs/by-name/ze/zeroad/package.nix), so it is the runnable attr.
    # COST, measured at this pin, and the first version of this comment got it
    # wrong: `hydraPlatforms = [ ]` is on the WRAPPER
    # (pkgs/by-name/ze/zeroad/package.nix:34), not on zeroad-unwrapped, whose
    # meta.platforms does include x86_64-linux. So the heavy engine IS in the
    # public cache: cache.nixos.org/z1lwyr78xcz9rfi0yrhlmfa1g8fjm86p.narinfo
    # (0ad-0.28.0) returns 200, FileSize 5147466 (4.91 MiB), NarSize 20262000
    # (19.32 MiB). What the cache does NOT have is the data:
    # cache.nixos.org/h5n38spvl2i9xh08hj0yzmv35xf9mk6p.narinfo (0ad-data-0.28.0)
    # returns 404, so that derivation builds - it fetches
    # 0ad-0.28.0-unix-data.tar.xz from releases.wildfiregames.com, Content-Length
    # 1415012652 = 1.32 GiB (qalc), and copies it into the store. No compiler
    # work, no need to "build it once on the desktop and serve the laptops".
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
    # package: the engine installs the freeware assets on first run, per user.
    # Measured on this box, after a first run: the tree lands in
    # ~/.config/openra (Content/, ModMetadata/, Logs/, maps/, news.yaml), 55
    # files, 20613308 bytes = 19.66 MiB - NOT in ~/.local/share/openra, which
    # does not exist. That first launch needs internet; a LAN game after it
    # does not.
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

  # Ports a player needs OPEN when they HOST a game - destination ports. A
  # player who JOINS needs no dport rule for the game traffic itself: the
  # pinned firewall's input chain accepts `established` (the ct state vmap in
  # nixos/modules/services/networking/firewall-nftables.nix), so the joiner's
  # replies ride its own outbound connection. LAN discovery is the exception
  # twice: FreeCiv answers to a multicast group (4556, joiner side) and OpenRA
  # answers unicast from a fixed source port (lanReplySports), so neither reply
  # is a reverse tuple that conntrack marks established.
  #
  # Provenance: every port below has a source line, verified in this session.
  # The FIRST VERSION of this list used remembered defaults and was wrong on
  # four of five games - 8088, 12321, 10500, 21220 and 24000 open nothing the
  # pinned games listen on. Do not "restore" those numbers.
  #  - 20595/udp  0 A.D. - upstream manual, tag A26,
  #    binaries/data/mods/public/gui/manual/intro.txt:23: "The game uses UDP
  #    port 20595, so the host must configure their NAT/firewall/etc. to allow
  #    this". Agrees with the UPnP mapping in source/network/NetServer.cpp
  #    (protocall = "UDP") and with enet + miniupnpc in the pinned
  #    buildInputs. Tag caveat: A26 is the newest tag on the GitHub mirror, so
  #    read this as "unchanged since A26" - the 0.28.0 tree is not published
  #    there. The game is UDP-only; 8088 is not a 0 A.D. port.
  #  -  1234/tcp  OpenRA - OpenRA.Game/Settings.cs at tag release-20250330:
  #    ServerSettings.ListenPort = 1234; Network/Connection.cs uses TcpClient,
  #    so hosting is TCP ("Does OpenRA need UDP ports? No." - upstream FAQS).
  #    Direct Connect on this port needs no discovery rule. UDP 12321 (NAT
  #    introduction) and 10500 (mumble plugin) are not LAN hosting ports and
  #    are NOT opened.
  #  - 35891/udp  OpenRA "Local Network" list - BeaconLib is a pinned
  #    dependency (pkgs/games/openra/engines/release/deps.json:103,
  #    rix0rrr.BeaconLib) and ships as BeaconLib.dll in the built engine.
  #    Beacon.cs:19 `DiscoveryPort = 35891`; the host binds it (Beacon.cs:30
  #    Bind(IPAddress.Any, DiscoveryPort)); the joiner broadcasts a probe to
  #    broadcast:35891 (Probe.cs:106). So the HOST needs inbound dport 35891 to
  #    hear the probe, and the joiner needs the answer, which comes from sport
  #    35891 - lanReplySports.
  #  -  2100/tcp  Warzone 2100 - doc/hosting/DedicatedHost.md: "--gameport ...
  #    By default it will try to run on port 2100", "check that your firewall
  #    is accepting incoming TCP connections on the given port", nftables
  #    example `tcp dport { 2100-2105 }`. Concurrent games on one host need
  #    distinct ports - add 2101, 2102, ... here when that happens.
  #  -  5556/tcp  FreeCiv - man6/freeciv-server.6 shipped by the pinned
  #    package: "-p ... the TCP port number ... the default of 5556 decimal".
  #  -  4555/udp  FreeCiv LAN announce, HOST side - server/sernet.h:24 at tag
  #    R3_2_6 "#define SERVER_LAN_PORT 4555"; server_open_socket() binds UDP
  #    4555 on INADDR_ANY and joins the multicast group (sernet.c:1310, 1316),
  #    and the announcements arrive on that socket.
  #  -  4556/udp  FreeCiv LAN answer, JOINER side - send_lanserver_response()
  #    sends to the multicast group at SERVER_LAN_PORT + 1 = 4556 (sernet.c:1582,
  #    1589), so the answering host SENDS and the joining client RECEIVES. Every
  #    family host enables this module, so both sides carry the rule and the LAN
  #    list works; a joiner without it (server-nike, the CachyOS p16) gets an
  #    empty list and must use "Connect to Server" with address + 5556.
  #  - 15000/tcp  Wesnoth - doc/man/wesnothd.6 at tag 1.18.7: "binds the
  #    server to the specified port. If no port is specified, port 15000 will
  #    be used". TCP; no Wesnoth UDP use is documented, so UDP 15000 is not
  #    opened.
  # A client-hosted Wesnoth game publishes nothing to the LAN here: the pinned
  # build has no avahi/zeroconf dependency (SDL2_net is in buildInputs, so this
  # is not a missing-library story), so join by Direct Connect, host = the
  # hosting account's LAN/Tailscale address, port 15000.
  lanGamePorts = {
    tcp = [
      "1234" # OpenRA (Settings.cs ListenPort at release-20250330)
      "2100" # Warzone 2100 (--gameport default)
      "5556" # FreeCiv (freeciv-server.6 default)
      "15000" # Wesnoth (wesnothd.6 default)
    ];
    udp = [
      "20595" # 0 A.D. (vendored manual, tag A26)
      "4555" # FreeCiv LAN announce, host side (SERVER_LAN_PORT, R3_2_6)
      "4556" # FreeCiv LAN answer, joiner side (SERVER_LAN_PORT + 1)
      "35891" # OpenRA LAN probe, host side (BeaconLib DiscoveryPort)
    ];
  };

  # UDP SOURCE ports a JOINING player must accept. A discovery probe goes to a
  # broadcast address, so the answer is not the reverse tuple and conntrack does
  # not mark it established - the joiner needs an explicit `udp sport` rule.
  # OpenRA's LAN list is the case: the answer comes from the host's UDP 35891
  # (Beacon.cs binds DiscoveryPort) to an ephemeral client port.
  lanReplySports = {
    udp = [ "35891" ];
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

    lanReplySports = mkOption {
      type = types.submodule {
        options = {
          udp = mkOption {
            type = types.listOf types.str;
            default = lanReplySports.udp;
            description = "UDP source ports to accept on a joining player.";
          };
        };
      };
      default = lanReplySports;
      description = ''
        UDP source ports a JOINING player must accept, emitted as
        `udp sport { ... } accept` through lib.privateNetSportRules, scoped to
        the same private ranges. Needed for LAN discovery answers that are not
        reverse tuples: OpenRA's "Local Network" list answers a broadcast probe
        from the host's UDP 35891 to an ephemeral client port, so conntrack
        leaves it untracked and the input policy drops it.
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

    networking.firewall.extraInputRules =
      (import ../lib).privateNetRules {
        tcp = cfg.lanHostPorts.tcp;
        udp = cfg.lanHostPorts.udp;
      }
      + "\n"
      + (import ../lib).privateNetSportRules {
        udp = cfg.lanReplySports.udp;
      };
  };
}
