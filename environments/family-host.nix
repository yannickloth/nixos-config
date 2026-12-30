# Shared module set for every family host: laptop-hera, laptop-p16,
# laptop-xps, desktop-leto and server-nike. Chassis-independent family policy.
#
# IVP: these modules have the same change-driver set
# {D-SERVICE, D-APP, D-DESKTOP, D-HARDWARE, D-SECURITY, D-SYSTEM} — they change
# when a service/app/desktop-stack/peripheral/security/base policy changes, not
# when a *host* or a *chassis* changes.
#
# Split (2026-11-24, out of the former family-laptop monolith):
#   - family-host.nix (this file): everything every family machine gets.
#     server-nike — a tower used daily as a desktop, with an RTX 3060 and no
#     iGPU — imports it directly, so its desktop/service policy stays identical
#     to laptop-p16's by construction.
#   - family-laptop.nix: family-host + the portable-chassis layer
#     (environments/laptop.nix power management + nftables firewall) and the
#     Intel iGPU VA-API stack, which only hosts with an iGPU may load (it
#     mkForces hardware.graphics.extraPackages to the Intel media drivers).
#
# Timezone: roles/base.nix defaults to Europe/Luxembourg; no environment pins
# its own — one source, no mkForce arms race.
{ config, lib, ... }:

let
  # The service directories follow the users who actually configured the service:
  # the paths are per-user options in the home-manager module
  # (users/nicky/nicky-hm.nix:218-219 sets unsloth-studio.podmanStorageRoot and
  # .dataDir), so gating the rules on ONE user's flag is a coupling - a
  # second account that enables Studio (users/aeiuno/aeiuno-hm.nix invites exactly
  # that) would get a missing graphroot, and podman fails every command when its
  # storage.conf path is absent. So every user's own settings produce their own
  # directory, with their own ownership. Only /data paths are in scope here - the
  # defaults of these options are inside $HOME, and the home tree is not this
  # module's business.
  #
  # Rules are (path, line) records, not strings: the host-managed opt-out and the
  # uniqueness assertion below both need the path, and reading it back out of
  # generated tmpfiles text would mean parsing my own output.
  studioUsers = lib.filterAttrs (_: uc: uc.enable or false) (
    lib.mapAttrs (_: u: u.unsloth-studio or { }) config.home-manager.users
  );
  onData = p: p != null && lib.strings.hasPrefix "/data/" p;
  allDataDirRules = [
    {
      path = "/data";
      line = "d /data 0755 root root -"; # root-FS dir on hosts with no second volume; mount point on the others
    }
  ]
  ++ lib.optionals config.services.postgresql.enable [
    {
      path = "/data/postgres";
      line = "d /data/postgres 0750 postgres postgres -"; # PostgreSQL 18 cluster
    }
  ]
  ++ lib.concatMap (
    u:
    let
      uc = config.home-manager.users.${u}.unsloth-studio;
    in
    lib.optionals (onData uc.dataDir) [
      {
        path = uc.dataDir;
        line = "d ${uc.dataDir} 0700 ${u} ${u} -"; # Studio model data (HF cache, host drop)
      }
    ]
    ++ lib.optionals (onData uc.podmanStorageRoot) [
      {
        path = uc.podmanStorageRoot;
        # Studio's container backend: the graphroot its own storage.conf points
        # at (unsloth-studio.podmanStorageRoot). Not the system podman storage,
        # which stays at the default /var/lib/containers/storage.
        line = "d ${uc.podmanStorageRoot} 0755 ${u} ${u} -";
      }
    ]
  ) (lib.attrNames studioUsers);
  # The host-managed opt-out: see the comment on the rules below.
  dataDirRules = lib.filter (
    r: !(lib.lists.elem r.path config.roles.family-host.hostManagedDataDirs)
  ) allDataDirRules;
in

{
  imports = [
    # Roles / base policy.
    ../roles/base.nix
    ../roles/bees.nix
    ../roles/data-dir-ownership.nix
    ../roles/fonts.nix
    ../roles/i18n/fr_BE.nix
    ../roles/nix-gc.nix
    ../roles/psd.nix
    ../roles/shell.nix

    # Desktop / display / audio.
    ../desktop/console.nix
    ../desktop/pipewire.nix
    ../desktop/xserver.nix
    ../desktop/xwayland.nix

    # Apps / language toolchains.
    ../apps/android.nix
    ../apps/appimage.nix
    ../apps/flatpak.nix
    ../apps/gstreamer.nix
    ../apps/java.nix
    ../apps/kdeconnect.nix
    ../apps/purescript.nix
    ../apps/solidcraft.nix
    ../apps/typst.nix
    ../apps/waydroid.nix

    # Games.
    ../games/games.nix
    ../games/free-games.nix
    ../games/steam.nix

    # Hardware.
    ../hardware/bluetooth.nix
    ../hardware/firmware.nix
    ../hardware/intel_cpu.nix
    ../hardware/pcscd.nix
    ../hardware/printers/brother-mfcl2700dw.nix
    ../hardware/printers/canon-selphy-cp1300.nix
    ../hardware/printers/epson-xp15000.nix
    ../hardware/thunderbolt.nix

    # Security.
    ../security/apparmor.nix
    ../security/sudo.nix
    ../security/tpm.nix
    ../security/yubikey.nix

    # Services.
    ../services/avahi.nix
    ../services/xrdp.nix
    ../services/clamav.nix
    ../services/libvirt.nix
    ../services/malcontent.nix
    ../services/network-manager.nix
    ../services/nix-serve.nix
    ../services/openssh.nix
    ../services/plantuml.nix
    ../services/podman.nix
    ../services/postgresql.nix
    ../services/printing.nix
    ../services/samba.nix
    ../services/scanning.nix
    ../services/sonos.nix
    ../services/ssh-user-keys.nix
    ../services/syncthing
    ../services/tor.nix
  ];

  # Distribute the family SSH identities + authorized_keys on every host
  # (see services/ssh-user-keys.nix). Not chassis-specific: desktop-leto and
  # server-nike get them too.
  services.sshUserKeys.enable = true;

  # xRDP — allows concurrent X11 sessions on virtual displays while the
  # physical console stays on Wayland/KWin.  Every host gets both the server
  # (services/xrdp.nix) and the client (krdc in roles/system.nix) so that
  # every machine can be remotely accessed from any other.
  services.xrdp.enable = true;

  # Flatpak apps installed per-user that malcontent's allowlist gates for the
  # kids (malcontent only filters flatpak apps; it filters per-user apps by
  # app id just like system ones). Kept in sync with the allowlist in
  # services/malcontent.nix. Browsers stay in Nix: Firefox needs its
  # declarative kid policies (users/kid-firefox-policies.nix). The kids'
  # office/creative/media/mail/games apps (libreoffice, gimp, krita, VLC,
  # Geary, the KDE mini-games) come from flatpak so malcontent can gate them
  # without a Nix rebuild, while adults get those apps natively via
  # home-manager — one source per user, never native + flatpak both.
  # Overrides grant access to the shared family drop folder (/filedrop).
  # The kids' file manager (Dolphin) is native, not flatpak: it needs
  # group/ACL access to /filedrop (filedrop group), which a sandboxed
  # flatpak can't use — see the rule of thumb in users/readmes/parents.md.
  # adultApps is the same list minus the apps nicky/aeiuno already have from
  # Nixpkgs (gimp, krita, libreoffice, vlc, obsidian, dolphin, gwenview,
  # kalk, okular, calibre, filelight), so the adults never end up with two
  # copies of an app.
  # Note: KDE's Minesweeper is org.kde.kmines on Flathub (org.kde.Mines is a
  # nonexistent id), and replaces GNOME Mines (removed: duplicates kmines).
  # Every id below MUST resolve on flathub, or the whole per-user install unit
  # fails and skips the apps after it. Two were wrong and are now fixed:
  #   - org.gnome.Clocks -> org.gnome.clocks (Flathub uses the lowercase id)
  #   - org.gnome.SystemMonitor -> removed, it is not on Flathub at all
  #     (`flatpak remote-info flathub org.gnome.SystemMonitor` shows no ref).
  #     It was a default desktop tool rather than a gated kids' app; add it
  #     natively to home-manager (pkgs.gnome-system-monitor) if wanted.
  # Check a new id with: flatpak remote-info flathub app/<id>/x86_64/stable
  #
  # Lives here (not in roles/base.nix) because the apps.flatpak option is
  # defined by apps/flatpak.nix, which family-host.nix imports — every family
  # host (server-nike included) therefore has the option.
  apps.flatpak = {
    enable = lib.mkDefault true;
    apps = [
      "app/org.gnome.Cheese/x86_64/stable"
      "app/org.gnome.clocks/x86_64/stable"
      "app/org.gnome.Geary/x86_64/stable"
      "app/org.gnome.Logs/x86_64/stable"
      "app/org.gnome.Maps/x86_64/stable"
      "app/org.gnome.Nibbles/x86_64/stable"
      "app/org.gnome.Chess/x86_64/stable"
      "app/org.atheme.audacious/x86_64/stable"
      "app/org.kde.granatier/x86_64/stable"
      "app/org.kde.gwenview/x86_64/stable"
      "app/org.kde.kalk/x86_64/stable"
      "app/org.kde.katomic/x86_64/stable"
      "app/org.kde.kblocks/x86_64/stable"
      "app/org.kde.kbreakout/x86_64/stable"
      "app/org.kde.kdiamond/x86_64/stable"
      "app/org.kde.kmahjongg/x86_64/stable"
      "app/org.kde.kmines/x86_64/stable"
      "app/org.kde.kpat/x86_64/stable"
      "app/org.kde.kshisen/x86_64/stable"
      "app/org.kde.ksudoku/x86_64/stable"
      "app/org.kde.krita/x86_64/stable"
      "app/org.kde.kwordquiz/x86_64/stable"
      "app/org.kde.khangman/x86_64/stable"
      "app/org.kde.kanagram/x86_64/stable"
      "app/org.kde.kturtle/x86_64/stable"
      "app/org.kde.kgeography/x86_64/stable"
      "app/org.kde.kalgebra/x86_64/stable"
      "app/org.kde.kig/x86_64/stable"
      "app/org.kde.kstars/x86_64/stable"
      "app/org.kde.okular/x86_64/stable"
      "app/org.kde.filelight/x86_64/stable"
      "app/org.gimp.GIMP/x86_64/stable"
      "app/com.calibre_ebook.calibre/x86_64/stable"
      "app/org.libreoffice.LibreOffice/x86_64/stable"
      "app/org.videolan.VLC/x86_64/stable"
      "app/md.obsidian.Obsidian/x86_64/stable"
      "app/org.stellarium.Stellarium/x86_64/stable"
      "app/edu.mit.Scratch/x86_64/stable"
      "app/io.gdevelop.ide/x86_64/stable"
      "app/org.geogebra.GeoGebra/x86_64/stable"
    ];
    adultApps = [
      "app/org.gnome.Cheese/x86_64/stable"
      "app/org.gnome.clocks/x86_64/stable"
      "app/org.gnome.Geary/x86_64/stable"
      "app/org.gnome.Logs/x86_64/stable"
      "app/org.gnome.Maps/x86_64/stable"
      "app/org.stellarium.Stellarium/x86_64/stable"
    ];
    overrides = {
      "org.kde.krita" = [ "--filesystem=/filedrop" ];
      "org.gimp.GIMP" = [ "--filesystem=/filedrop" ];
      "org.libreoffice.LibreOffice" = [ "--filesystem=/filedrop" ];
      "org.videolan.VLC" = [ "--filesystem=/filedrop" ];
      "md.obsidian.Obsidian" = [ "--filesystem=/filedrop" ];
    };
  };

  # /data is a separate LUKS+btrfs volume on laptop-p16, laptop-hera,
  # server-nike and desktop-leto. On the hosts without a second drive
  # (laptop-xps) these rules create /data itself as a plain root-disk directory,
  # so their data is not encrypted at rest; tmpfiles creates the leading dir as
  # root and the subdirs below as the appropriate user.
  #
  # What these rules do to a directory that ALREADY exists, because it decided a
  # bug: the `d` type adjusts mode and ownership when they are specified - pinned
  # tmpfiles.d(5), read on this host from
  # the installed tmpfiles.d(5) man page, line 207: "Create a directory.
  # The mode and ownership will be adjusted if specified." And
  # systemd-tmpfiles-setup.service is ordered After=local-fs.target (measured from
  # /etc/systemd/system/systemd-tmpfiles-setup.service), i.e. after every unit
  # inside the mount chain, so these rules are the LAST writer of a /data dir's
  # mode. A host that manages such a dir itself lists it in
  # roles.family-host.hostManagedDataDirs (roles/data-dir-ownership.nix) and gets
  # no rule for it: server-nike sets 2770 setgid group-write on /data/unsloth and
  # /data/containers/nicky in hosts/server-nike/server-nike.nix:153-172 (`chmod 2770`
  # at :170 for those two, at :168 for /data/sync; re-measured 2026-12-26 - the
  # unit shifted by one line since this note was written) - the Studio-external share and
  # podman storage. The text here used to claim
  # "d only creates what is missing, so server-nike's stricter modes are never
  # overwritten", the opposite of what tmpfiles does: it reset server-nike's dirs
  # to 0700/0755 nicky:nicky on every activation.
  #
  # Each service directory is created only when the service that uses it is on.
  # This matters beyond tidiness: on a host whose /data is the game volume
  # (desktop-leto), an unconditional rule would create the PostgreSQL cluster
  # directory *on that volume*, and postgres would use it; the same rules litter
  # every host with directories nothing consumes.
  systemd.tmpfiles.rules = map (r: r.line) dataDirRules;

  assertions = [
    {
      # Two accounts enabling Studio on the same dataDir emit two `d` lines for one
      # path, and tmpfiles applies them in order: the last owner wins silently and
      # the other account's Studio runs against a dir owned by someone else.
      assertion = (map (r: r.path) dataDirRules) == (lib.lists.unique (map (r: r.path) dataDirRules));
      message = "environments/family-host.nix: two users' unsloth-studio.dataDir / podmanStorageRoot resolve to the same /data path, so two tmpfiles rules claim one directory and the last owner wins. Give each account its own dataDir and podmanStorageRoot.";
    }
  ];
}
