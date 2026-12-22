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
  # Provenance, stated honestly:
  #  - Wesnoth 15000/tcp: verified in this session from the wesnothd(6) man
  #    page ("If no port is specified, port 15000 will be used").
  #  - 0 A.D. 8088: upstream default. 0 A.D. hosts via STUN, and the project's
  #    own forum states STUN "allows hosting games without configuring the
  #    firewall and router" (wildfiregames.com, "Configure my own multiplayer
  #    lobby"), so this rule is a convenience, not a requirement. Not
  #    re-verified against upstream source in this session.
  #  - OpenRA 12321/10500, Warzone 2100 21220, FreeCiv 24000: upstream
  #    defaults, NOT re-verified in this session. scripts/free-games-lan-test.sh
  #    settles each one on the real hosts; drop any port that test shows is
  #    unused.
  lanGamePorts = {
    tcp = [
      "8088" # 0 A.D.
      "15000" # Wesnoth (wesnothd default)
      "21220" # Warzone 2100
      "24000" # FreeCiv server
    ];
    udp = [
      "8088" # 0 A.D.
      "10500" # OpenRA NAT introduction
      "12321" # OpenRA game server
      "15000" # Wesnoth
      "21220" # Warzone 2100
    ];
  };

  # AppArmor confines the kids' native game binaries with `deny network,`
  # (security/apparmor.nix). A confined game cannot host or join a LAN match,
  # so these network games must stay out of that list. This assertion turns
  # that rule into a build-time gate.
  kidProfileConflicts = builtins.filter (
    n: builtins.match "kid-(zeroad|openra|warzone2100|freeciv|wesnoth)(-.*)?" n != null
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
      defaultText = literalExpression "gamesPackages";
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
        assertion = config.networking.nftables.enable;
        message = "games/free-games.nix: the scoped game-port rules require networking.nftables.enable";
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
    environment.systemPackages = cfg.packages;

    networking.firewall.extraInputRules = (import ../lib).privateNetRules {
      tcp = cfg.lanHostPorts.tcp;
      udp = cfg.lanHostPorts.udp;
    };
  };
}
