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
    # Warzone 2100 - RTS with a LAN/online lobby. Join is by address
    # (--join <host>, src/clparse.cpp:411); the public lobby is outbound HTTPS
    # to wzlobby.wz2100.net (src/net/netlobby.cpp:160), so a LAN-only game
    # needs no lobby port and no port 9999 (that number is absent from the
    # 4.7.0 tree).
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
    # second package ("Host Networked Game" starts wesnothd itself). Desktop
    # file org.wesnoth.Wesnoth.desktop.
    # Discovery: nothing announces a client-hosted game to the LAN here - the
    # pinned build has no avahi and the binary carries no mdns/5353 string
    # (checked in the built bin/wesnoth and in the .drv input list). SDL2_net IS
    # in buildInputs, so this is not a missing-library story. Join path:
    # Multiplayer -> Connect to Server, host = the hosting account's LAN
    # (or Tailscale) address, port 15000.
    wesnoth
    # MegaGlest is NOT installed: owner's decision 2026-12-22.
  ];

  # ---- Firewall model ------------------------------------------------------
  #
  # Three rule groups, each with its own scope, because the three kinds of
  # traffic do not cross the same boundaries:
  #
  #  1. GAME TRAFFIC, host side (destination ports). A player who JOINS needs
  #     no dport rule for it: the pinned firewall's input chain accepts
  #     `ct state established,related` (the vmap in
  #     nixos/modules/services/networking/firewall-nftables.nix), so the
  #     joiner's replies ride its own outbound connection. Reachable over the
  #     LAN AND over Tailscale, so its source scope is LAN + tailnet.
  #  2. LAN DISCOVERY, host side (destination ports). OpenRA's beacon probe and
  #     FreeCiv's LAN announce arrive as a broadcast (255.255.255.255,
  #     Probe.cs:106) or a TTL-1 multicast (group 225.1.1.1,
  #     utility/shared.c:1676, SERVER_LAN_TTL 1 in server/sernet.h:25). Neither
  #     crosses a router or a Tailscale mesh, so the tailnet half of these rules
  #     buys exposure and delivers nothing: their scope is the LAN subnet only.
  #  3. DISCOVERY ANSWER, joiner side (source port + destination range). The
  #     probe's tuple is joiner:ephemeral -> 255.255.255.255:35891, so the
  #     answer arrives from host:35891 as a NEW conntrack entry - the vmap
  #     sends `new` to input-allow, where only an explicit rule can accept it.
  #     The answer's destination is the joiner's ephemeral port (Probe.cs:40
  #     binds IPEndPoint(IPAddress.Any, 0)), so the rule is bounded by
  #     `udp dport <ephemeral range>`: without that bound the rule accepts every
  #     UDP port on the machine, which is a firewall-wide hole, not a game rule.
  #
  # Every port carries its source. The FIRST version of this list used
  # remembered defaults and was wrong on four of five games - 8088, 12321,
  # 10500, 21220 and 24000 open nothing the pinned games listen on. Do not
  # "restore" those numbers; 12321 and 10500 do not appear anywhere in the
  # pinned OpenRA 20250330 tree.
  #  - 20595/udp  0 A.D. - upstream manual, tag A26,
  #    binaries/data/mods/public/gui/manual/intro.txt:23: "The game uses UDP
  #    port 20595, so the host must configure their NAT/firewall/etc. to allow
  #    this". Agrees with the UPnP mapping in source/network/NetServer.cpp
  #    (protocall = "UDP") and with enet + miniupnpc in the pinned buildInputs.
  #    Tag caveat: A26 is the newest tag on the GitHub mirror, so read this as
  #    "unchanged since A26" - the 0.28.0 tree is not published there. The game
  #    is UDP-only, and its lobby is internet-only: on a LAN the join path is
  #    "Join game" + the host's address.
  #  -  1234/tcp  OpenRA - OpenRA.Game/Settings.cs:51 at tag release-20250330
  #    `ListenPort = 1234`; Network/Connection.cs:109,142-143 uses TcpClient.
  #    Direct Connect to host:1234 is the full join path and needs no discovery
  #    rule. Note the LAN list joins 1234, not the beacon's advertised port: the
  #    beacon advertises a random 2048-59999 value (MasterServerPinger.cs:69)
  #    and the payload carries 0.0.0.0:<ListenPort> (GameServer.cs:219), and
  #    ServerListLogic.cs:506 rewrites only the address.
  #  -  2100/tcp  Warzone 2100 - src/shared/configuration.cpp `#define
  #    GAMESERVERPORT 2100`, doc/hosting/DedicatedHost.md:20 ("By default it
  #    will try to run on port 2100"), :46 ("accepting incoming TCP
  #    connections"), nftables example `tcp dport { 2100-2105 }`. Concurrent
  #    games on one host need distinct ports - add 2101, 2102, ... here.
  #  -  5556/tcp  FreeCiv - man6/freeciv-server.6 shipped by the pinned
  #    package: "-p ... the TCP port number ... the default of 5556 decimal".
  #  - 15000/tcp  Wesnoth - doc/man/wesnothd.6 at tag 1.18.7: "binds the server
  #    to the specified port. If no port is specified, port 15000 will be used".
  #  - 35891/udp  OpenRA LAN probe, host side - BeaconLib is a pinned
  #    dependency (pkgs/games/openra/engines/release/deps.json:103,
  #    rix0rrr.BeaconLib) and ships as BeaconLib.dll. Beacon.cs:19
  #    `DiscoveryPort = 35891`, Beacon.cs:30 binds it, Probe.cs:106 broadcasts
  #    the probe to it.
  #  -  4555/udp  FreeCiv LAN announce, host side - server/sernet.h:24 at
  #    R3_2_6 `#define SERVER_LAN_PORT 4555`; server_open_socket() binds UDP
  #    4555 (bind at sernet.c:1324) and joins the group (IP_ADD_MEMBERSHIP at
  #    sernet.c:1348, group 225.1.1.1, utility/shared.c:1676).
  #  -  4556/udp  FreeCiv LAN answer, JOINER side - send_lanserver_response()
  #    sends to the group at SERVER_LAN_PORT + 1 = 4556 (sernet.c:1582, 1589);
  #    the client binds 4556 and joins (client/servers.c:453,459,506). The
  #    server's answer socket is created unbound (sernet.c:1571-1573), so its
  #    SOURCE port is ephemeral - a `udp sport 4556` rule would not work, the
  #    dport shape is the only correct one. Consequence to accept: this rule
  #    also accepts unicast UDP/4556 from anything in its source scope, and the
  #    LAN server list is unauthenticated, so a LAN-adjacent device can inject
  #    rows into it. The kid's safe join path is "Connect to Server" + 5556.
  #  - 35891 sport + dport 32768-60999, joiner side - the answer to the OpenRA
  #    probe. Source scope is the LAN subnet (the probe is a broadcast), and the
  #    destination is bounded by the ephemeral range, read live from
  #    /proc/sys/net/ipv4/ip_local_port_range = "32768 60999". If you change
  #    that sysctl, widen lanReplyDestPorts to match.
  #
  # IPv6: game-traffic rules carry an ip6 half (source fe80::/10, fc00::/7, so
  # the Tailscale fd7a:: ULA path works). The discovery and reply rules are
  # IPv4-ONLY: BeaconLib binds AF_INET only (Beacon.cs:30
  # Bind(IPEndPoint(IPAddress.Any, DiscoveryPort))) and probes
  # IPAddress.Broadcast, and FreeCiv's default group is IPv4 225.1.1.1. An ip6
  # sport rule would match every host on the link and protect nothing. FreeCiv
  # gap, recorded: if the LAN ever hands out global IPv6 addresses, a v6
  # announce from a GUA source falls outside fe80::/10 + fc00::/7 and the v6 LAN
  # list stays empty. Not a problem today (no GUA on this LAN).
  #
  # Debug switch: these rules carry `counter`, so `nft list ruleset` shows their
  # packet counts. Dropped packets are silent by default
  # (networking.firewall.logRefusedPackets defaults to false); set it true, with
  # logRefusedUnicastsOnly = false, to see a discovery drop in the journal.

  # The source ranges live in the options (lanSourceRanges = LAN + tailnet,
  # lanSubnetRanges = LAN only) and are passed to the helpers as their `v4`
  # parameter; narrow them per site.
  gamePorts = {
    tcp = [
      "1234" # OpenRA (Settings.cs:51 ListenPort at release-20250330)
      "2100" # Warzone 2100 (GAMESERVERPORT)
      "5556" # FreeCiv (freeciv-server.6 default)
      "15000" # Wesnoth (wesnothd.6 default)
    ];
    udp = [
      "20595" # 0 A.D. (vendored manual, tag A26)
    ];
  };

  discoveryPorts = {
    udp = [
      "35891" # OpenRA LAN probe, host side (BeaconLib DiscoveryPort)
      "4555" # FreeCiv LAN announce, host side (SERVER_LAN_PORT, R3_2_6)
      "4556" # FreeCiv LAN answer, joiner side (SERVER_LAN_PORT + 1)
    ];
  };

  replySports = {
    udp = [ "35891" ];
  };

  # The joiner's ephemeral source ports, /proc/sys/net/ipv4/ip_local_port_range.
  ephemeralV4 = [ "32768-60999" ];

  # AppArmor confines the kids' native game binaries with `deny network,`
  # (security/apparmor.nix), and a confined game cannot host or join a LAN
  # match, so these network games must stay out of that list. The gate reads the
  # profile TEXT, not the policy name: security/apparmor.nix builds
  # `profile kid-<pkg>-<bin> /nix/store/*-<pkg>*/bin/<bin> { ... }` with
  # `deny network,` inside, so a profile that confines one of these binaries
  # under an unusual name is still caught. Measured: 19 kid-* profiles on
  # laptop-xps carry `deny network`, none of them names a game binary here.
  gameBinaryNames = [
    "0ad"
    "pyrogenesis"
    "zeroad"
    "openra"
    "warzone"
    "freeciv"
    "wesnoth"
  ];
  kidProfileConflicts = builtins.filter (
    n:
    let
      p = config.security.apparmor.policies.${n};
      text = p.profile or "";
    in
    builtins.isString text
    && (builtins.match ".*deny network.*" text != null)
    && (builtins.any (g: lib.strings.hasInfix g text) gameBinaryNames)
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

    lanSourceRanges = mkOption {
      type = types.listOf types.str;
      default = [
        "192.168.178.0/24"
        "100.64.0.0/10"
      ];
      example = literalExpression ''[ "192.168.178.0/24" "100.64.0.0/10" ]'';
      description = ''
        IPv4 source ranges for the game-traffic rules: the fleet's LAN plus the
        Tailscale CGNAT range, because game traffic reaches a host over both.
        Deliberately narrower than lib.privateV4 (which also carries 10/8 and
        172.16.0.0/12): these rules travel with the laptops, and a hotel network
        in 10/8 is not the family's LAN.
      '';
    };

    lanSubnetRanges = mkOption {
      type = types.listOf types.str;
      default = [ "192.168.178.0/24" ];
      description = ''
        IPv4 source ranges for the LAN discovery rules and the discovery-answer
        rule. LAN subnet only: the probe is a broadcast
        (Probe.cs:106 IPAddress.Broadcast) and FreeCiv's announce is a TTL-1
        multicast (sernet.h:25 SERVER_LAN_TTL 1), so neither arrives over
        Tailscale, and the answer is accepted only from the LAN.
      '';
    };

    lanHostPorts = mkOption {
      type = types.submodule {
        options = {
          tcp = mkOption {
            type = types.listOf types.str;
            default = gamePorts.tcp;
            description = "TCP ports opened for hosting, from lanSourceRanges only.";
          };
          udp = mkOption {
            type = types.listOf types.str;
            default = gamePorts.udp;
            description = "UDP ports opened for hosting, from lanSourceRanges only.";
          };
        };
      };
      default = gamePorts;
      description = ''
        Destination ports a player needs open to HOST a game, accepted from
        lanSourceRanges (LAN + tailnet). An ip6 half is emitted for these, so
        the Tailscale IPv6 path works. A joining player needs no rule for game
        traffic: the firewall accepts established.
      '';
    };

    lanDiscoveryPorts = mkOption {
      type = types.submodule {
        options = {
          udp = mkOption {
            type = types.listOf types.str;
            default = discoveryPorts.udp;
            description = "UDP discovery ports, from lanSubnetRanges only.";
          };
        };
      };
      default = discoveryPorts;
      description = ''
        Destination ports for LAN game discovery (OpenRA's beacon, FreeCiv's LAN
        announce/answer). IPv4-only and LAN-only: broadcast and TTL-1 multicast
        never route, so a tailnet half of these rules is exposure with no
        benefit. Drop them and every game is still joinable by address -
        OpenRA Direct Connect on 1234, FreeCiv "Connect to Server" on 5556,
        Wesnoth "Connect to Server" on 15000, Warzone join by address on 2100,
        0 A.D. "Join game" by address.
      '';
    };

    lanReplySports = mkOption {
      type = types.submodule {
        options = {
          udp = mkOption {
            type = types.listOf types.str;
            default = replySports.udp;
            description = "UDP source ports to accept on a joining player.";
          };
        };
      };
      default = replySports;
      description = ''
        UDP source ports a JOINING player must accept, as
        `udp sport { ... } udp dport { <ephemeral> } accept` from
        lanSubnetRanges. OpenRA's LAN list needs it: the probe goes to
        255.255.255.255:35891, so the answer from host:35891 to the joiner's
        ephemeral port is a NEW conntrack entry, not established, and the input
        policy drops it. Empty list = no such rule, and the LAN list stays empty
        while Direct Connect on 1234 keeps working.
      '';
    };

    lanReplyDestPorts = mkOption {
      type = types.listOf types.str;
      default = ephemeralV4;
      example = literalExpression ''[ "32768-60999" ]'';
      description = ''
        Destination range bound on the discovery-answer rule. The answer's
        destination is the joiner's ephemeral port (Probe.cs:40 binds
        IPAddress.Any, port 0), so this is the ephemeral local port range -
        /proc/sys/net/ipv4/ip_local_port_range on the fleet is "32768 60999".
        Without a bound the rule accepts every UDP port on the machine, which is
        a firewall-wide hole, not a game rule. Widen it if you change that
        sysctl.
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
          profile that carries `deny network,` and names one of the free-game
          binaries (${toString gameBinaryNames}). That confinement breaks LAN
          play - remove the profile, do not add these games to the kid
          confinement list.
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
    # its wrapper's meta.hydraPlatforms is [], so it builds from source).
    #   0 A.D.    0ad.desktop, 0ad.png                        (s) zeroad-unwrapped installPhase
    #   OpenRA    openra-{ra,cnc,d2k}.desktop                  (m)
    #   Warzone   net.wz2100.warzone2100.desktop               (m)
    #   FreeCiv   org.freeciv.{gtk322,gtk3.mp,server}.desktop  (m)
    #   Wesnoth   org.wesnoth.Wesnoth.desktop                  (m)
    # After a switch they sit under /run/current-system/sw/share/applications,
    # which is on every account's XDG_DATA_DIRS - the kid accounts included.
    #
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

    # Three scoped groups - see the model comment above. Each helper emits
    # nothing for an empty port list, and the empty results are dropped before
    # joining, so no blank lines reach extraInputRules.
    networking.firewall.extraInputRules = lib.concatStringsSep "\n" (
      builtins.filter (s: s != "") [
        # 1. game traffic: LAN + tailnet, both families, counted
        ((import ../lib).privateNetRules {
          tcp = cfg.lanHostPorts.tcp;
          udp = cfg.lanHostPorts.udp;
          v4 = concatStringsSep ", " cfg.lanSourceRanges;
          counter = true;
        })
        # 2. LAN discovery: LAN subnet, IPv4 only, counted
        ((import ../lib).privateNetRules {
          udp = cfg.lanDiscoveryPorts.udp;
          v4 = concatStringsSep ", " cfg.lanSubnetRanges;
          v6 = false;
          counter = true;
        })
        # 3. discovery answer on the joiner: LAN subnet, IPv4 only, bounded to
        # the ephemeral destination range, counted
        ((import ../lib).privateNetSportRules {
          udp = cfg.lanReplySports.udp;
          dport = cfg.lanReplyDestPorts;
          v4 = concatStringsSep ", " cfg.lanSubnetRanges;
          counter = true;
        })
      ]
    );
  };
}
