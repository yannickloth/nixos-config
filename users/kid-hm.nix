# Shared home configuration for the kids' accounts (sven, aaron).
#
# Both kid accounts import this file (users/sven/sven-hm.nix,
# users/aaron/aaron-hm.nix), so everything a kid gets is declared ONCE and the
# two accounts cannot drift apart — the same reason users/common-hm.nix exists.
# Each per-kid file keeps only the account identity plus that kid's own extras.
#
# The policy side is already symmetric and lives on the system: malcontent
# allowlist + the 06:00-24:00 local session limit (services/malcontent.nix), the
# never-a-wheel-member assertion (security/kids.nix), the Tor port block
# (services/tor.nix), the kid Firefox policies (users/kid-firefox-policies.nix),
# the rw ACLs on /sync/<name>, /sync/FileDrop and the roms
# (services/syncthing/default.nix), and the /filedrop group (users/filedrop.nix).
#
# PKG RULE for kids — the office/creative/media/mail apps (LibreOffice, GIMP,
# Krita, VLC, Geary) are NOT listed here: they come as flatpaks
# (apps.flatpak.apps in environments/family-laptop.nix) precisely so malcontent
# can gate them without a rebuild. One source per user, never native + flatpak
# both (rule of thumb in users/readmes/parents.md). sven-hm.nix used to install
# libreoffice-qt6 next to the flatpak; that is why it is not here.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  # The AI harnesses (opencode, pi-coding-agent, hermes-agent) live in the
  # AI-unstable overlay (overlays/ai-unstable.nix). The NixOS hosts apply it to
  # every family account (users/ai-pkgs.nix); the standalone flake
  # (users/flake.nix, p16 on CachyOS) deliberately keeps the kids on plain
  # stable, where those attributes do not exist. The whole AI block below
  # (packages, opencode provider config, hermes activations) only applies when
  # the overlay is present, so the stable build keeps evaluating.
  hasAIPkgs = pkgs ? opencode && pkgs ? pi-coding-agent && pkgs ? hermes-agent;
in
{
  imports = [
    ./common-hm.nix
    ./emacs.nix
    ./kid-firefox-policies.nix
    ./natural-scroll.nix
    ./opencode.nix # opencode + pi provider/model config (proxy gateway + direct backends)
    ../packages/unsloth-studio/home.nix # Unsloth Studio backend + Unsloth Desktop
  ];

  # Enable the shared opencode/pi provider/model config. Uses the default
  # /etc/secrets path on NixOS hosts (the system agenix secret is shared).
  # Only applies where the AI overlay is present (see hasAIPkgs).
  opencode.enable = lib.mkIf hasAIPkgs true;

  # Unsloth Studio + Unsloth Desktop for each kid on the three non-inference
  # hosts (laptop-xps, laptop-hera, desktop-leto), where the family uses
  # Desktop instead of the Studio container. Each kid owns a $HOME and a unique
  # port (sven 28888, aaron 38888; nicky 8888, aeiuno 18888); the module
  # provisions the LiteLLM connection into the kid's native Studio database.
  # The ports are spaced far apart because Desktop probes a window of ports
  # around its configured one.
  unsloth-studio.enable = lib.elem config.commonHm.hostName [
    "laptop-xps"
    "laptop-hera"
    "desktop-leto"
  ];
  unsloth-studio.backend = "native";
  unsloth-studio.port = if config.home.username == "sven" then 28888 else 38888;

  # No jetbrains-toolbox here: the kids are too young for the IDEs it
  # manages (asked 2026-12-08). That also removes the last reference to
  # the stable channel's toolbox build, whose 3.1.0.62320 tarball host
  # 404s (the URL fix is in unstable only) — the kids' standalone
  # generation would have failed to fetch it.
  home.packages =
    with pkgs;
    [
      digikam # photo management / organizer
      extremetuxracer # high-speed arctic penguin racing game
      gcompris # educational game suite for young children
      google-chrome # web browser
      kdePackages.dolphin # native file manager (ACL access to /filedrop; see users/filedrop.nix)
      kdePackages.ktuberling # fun "potato head" constructor game for young kids
      keepassxc # password manager
      klavaro # full-featured touch typing tutor
      lutris # game library manager / launcher
      luanti # open-world Minecraft-style building game (formerly Minetest)
      neverball # tilt the ball through levels
      python3 # the "learning to code" language the kid READMEs advertise
      racket # programming language, includes the DrRacket IDE (for learning to code)
      supertux # Mario-style platformer with Tux
      supertuxkart # Tux kart racing
      tuxpaint # kid-friendly drawing
      tuxtype # touch typing tutor for kids
    ]
    # AI harnesses, overlay-gated (see hasAIPkgs): the thunks are only forced
    # when the overlay is present, so the stable build never looks them up.
    ++ lib.optional hasAIPkgs opencode
    ++ lib.optional hasAIPkgs pi-coding-agent
    ++ lib.optional hasAIPkgs hermes-agent;

  home.sessionVariables = {
    MOZ_ENABLE_WAYLAND = "1";
  };

  # home-manager's fontconfig (defaults to NixOS fonts.fontconfig.enable) writes
  # this; force overwrite of a pre-existing unmanaged file. When the
  # fontconfig module is disabled (e.g. standalone home-manager on CachyOS)
  # the file doesn't exist, so the entry must be disabled too.
  xdg.configFile."fontconfig/conf.d/10-hm-fonts.conf" = {
    enable = config.fonts.fontconfig.enable;
    force = true;
  };

  # Point the XDG user dirs into the kid's own syncthing folder
  # (/sync/<name>, reached through the ~/sync symlink), mirroring nicky/aeiuno.
  # KDE/Plasma and xdg-user-dirs pick these up so Desktop/Documents/... are
  # synced and backed up to nestor. Each kid has rw on /sync/<name> through a
  # named ACL (services/syncthing/default.nix), so the paths are derived from
  # the account name here rather than repeated per kid.
  xdg.configFile."user-dirs.dirs".force = true;

  xdg.userDirs = {
    createDirectories = false;
    enable = true;
    setSessionVariables = true; # keep legacy default
    desktop = "${config.home.homeDirectory}/sync/${config.home.username}/Desktop/";
    documents = "${config.home.homeDirectory}/sync/${config.home.username}/Documents/";
    download = "${config.home.homeDirectory}/sync/${config.home.username}/Downloads/";
    music = "${config.home.homeDirectory}/sync/${config.home.username}/Music/";
    pictures = "${config.home.homeDirectory}/sync/${config.home.username}/Pictures/";
    projects = "${config.home.homeDirectory}/sync/${config.home.username}/Projects/";
    publicShare = "${config.home.homeDirectory}/sync/${config.home.username}/Public/";
    templates = "${config.home.homeDirectory}/sync/${config.home.username}/Templates/";
    videos = "${config.home.homeDirectory}/sync/${config.home.username}/Videos/";
  };

  programs = {
    firefox = {
      enable = true;
      configPath = "${config.xdg.configHome}/mozilla/firefox";
    };
  };

  # hermes-agent provider config and .env are written by the shared
  # users/opencode.nix activations (only when the AI overlay is present).
}
