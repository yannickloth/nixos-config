{ config, lib, ... }:

with lib;
{
  # Every Linux user gets their own Steam library. The location is host-specific:
  # by default ~/.local/share/Steam; on desktop-leto the accounts install to the
  # data volume (/data/steam/<user>, hosts/desktop-leto/data-volume.nix), which is
  # where the per-user rule below matters most because that volume is shared by
  # every account on the box.
  #
  # The config prepares that: the directories, their ownership, and the dedup
  # instance. Registering a library with a running Steam is a per-account click,
  # not a config key - Steam owns ~/.config/Steam/libraryfolders.vdf and rewrites
  # it (add it in Steam: Settings -> Storage -> + Add Drive, then install into
  # that drive). The same is true of Lutris, where the install folder is chosen
  # per game: point it at /data/lutris/<user>. Runners and prefixes stay in
  # ~/.local/share/lutris. Both steps are written into the per-user readmes
  # (users/readmes/) and checked by the apply script, so the gap is visible.
  #
  # Nothing here can point a running Steam at a directory: Steam owns its library
  # list (~/.config/Steam/libraryfolders.vdf) and rewrites it itself, so the
  # per-account folder is added once by hand - Steam -> Settings -> Storage ->
  # Add Drive (the same for Lutris, per game, as its install folder). The config
  # creates the directories with the right ownership and dedups what lands in
  # them; users/readmes/parents.md carries the click-through for the family.
  # Writing libraryfolders.vdf from home-manager is deliberately not done: Steam
  # would overwrite it and the activation would fight the running client.
  #
  # Sharing a single Steam library between Linux users does not work for
  # Proton games: Wine deliberately refuses to use a prefix
  # (steamapps/compatdata/<appid>/pfx) that is not owned by the running user,
  # and Steam puts the prefix in the library where the game is installed. See
  # ValveSoftware/Proton#4820 (open since 2021). Reported as "wine: '...' is
  # not owned by you"; there is no supported way to redirect compatdata per
  # user, and symlink/bind-mount workarounds break on Steam updates.
  #
  # So instead of sharing the library, each account installs the games it
  # plays and btrfs block-level deduplication (roles/bees.nix) collapses the
  # duplicate game data back to one physical copy. The legacy /steamlib
  # subvolume is no longer a Steam library; it can be deleted once every
  # account has reinstalled the games it wants.
  programs.steam = {
    # The module's openFirewall flags accept these ports on *every* interface,
    # which on a roaming laptop exposes the Remote Play / game-transfer
    # listeners on hotel Wi-Fi. The scoped rules below replace them.
    dedicatedServer.openFirewall = false;
    enable = true;
    localNetworkGameTransfers.openFirewall = false;
    remotePlay.openFirewall = false;
  };

  # Steam ports (from nixpkgs' programs/steam.nix: dedicated 27015, Remote Play
  # TCP 27036-27037 + UDP 27031-27036 + 10400-10401, transfers 27040),
  # reachable from private ranges only. Needs the nftables backend.
  assertions = [
    {
      assertion = config.networking.nftables.enable;
      message = "games/steam.nix: the scoped Steam ports require networking.nftables.enable";
    }
  ];

  networking.firewall.extraInputRules = (import ../lib).privateNetRules {
    tcp = [ "27015" "27036" "27037" "27040" ];
    udp = [ "10400" "10401" "27015" "27031-27036" ];
  };
}
