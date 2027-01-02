{ lib, ... }:

with lib;
{
  imports = [
    # Include the results of the hardware scan.
    ./hardware-configuration.nix

    # Shared family-laptop module set (IVP; see the file header for the deltas).
    ../../environments/family-laptop.nix

    # The mount-point preparer module (roles/data-volume.nix): laptop-xps
    # declares no secondary volume, so mountPoints stays empty and no unit is
    # generated - but the module's always-evaluated assertions (the
    # reverse-inclusion one in particular) must exist on every host, or a host
    # could add a mount with no declaration and no warning (round 22).
    ../../roles/data-volume.nix

    # Pinned age host identity (services/host-age.nix): the keypair in
    # ssh-keys/hosts/laptop-xps is pinned as the /etc/ssh host key (private key installed per
    # secrets-structure/README.md) and audited against secrets.nix at build time.
    ../../services/host-age.nix
    {
      services.hostAge = {
        enable = true;
        pubKey = ../../ssh-keys/hosts/laptop-xps.pub;
      };
    }

    # laptop-xps-only modules (SONOS controller + extra Plasma packages; the
    # 16 GiB host also runs the lighter Plasma session). apps/wine.nix puts
    # wine in PATH so Lutris's system check finds a default runner.
    ../../apps/noson.nix
    ../../apps/wine.nix
    ../../desktop/plasma.nix

    # commonHm.hostName: home-manager modules cannot reach
    # config.networking.hostName, so the host name is passed explicitly.
    {
      home-manager.users.aeiuno = {
        imports = [ ../../users/aeiuno/aeiuno-hm.nix ];
        commonHm.hostName = "laptop-xps";
      };
    }
    {
      home-manager.users.nicky = {
        imports = [ ../../users/nicky/nicky-hm.nix ];
        commonHm.hostName = "laptop-xps";
      };
    }
    {
      home-manager.users.sven = {
        imports = [ ../../users/sven/sven-hm.nix ];
        commonHm.hostName = "laptop-xps";
      };
    }
    {
      home-manager.users.aaron = {
        imports = [ ../../users/aaron/aaron-hm.nix ];
        commonHm.hostName = "laptop-xps";
      };
    }
  ];
  # In this file comes everything that is specific to this host.
  networking.hostName = "laptop-xps"; # Define your hostname.

  # nicky's per-user units must survive logout (agenix, nestor-mount, the user
  # timers); Unsloth Desktop on this host has no service and starts its backend
  # on launch — same linger as laptop-p16 (Orca runtime server).
  users.users.nicky.linger = true;
  # aeiuno's opencode background service (users/opencode-serve.nix) must run
  # without a login, on every host — same linger mechanic.
  users.users.aeiuno.linger = true;

  # Rootless podman maps the user's UIDs through /etc/subuid. Do NOT write
  # these files with environment.etc: that creates /etc/subuid as a symlink,
  # and shadow's newuidmap opens it with O_NOFOLLOW and fails with
  # "cannot open /etc/subuid: Too many levels of symbolic links". The
  # users-groups activation writes real files from these ranges instead.
  # Values match what was already on disk (manual step, 2026-11-04), so this
  # keeps the existing mappings without remapping.
  users.users.nicky.subUidRanges = [
    {
      startUid = 100000;
      count = 65536;
    }
  ];
  users.users.nicky.subGidRanges = [
    {
      startGid = 100000;
      count = 65536;
    }
  ];
  users.users.aeiuno.subUidRanges = [
    {
      startUid = 165536;
      count = 65536;
    }
  ];
  users.users.aeiuno.subGidRanges = [
    {
      startGid = 165536;
      count = 65536;
    }
  ];
  users.users.sven.subUidRanges = [
    {
      startUid = 231072;
      count = 65536;
    }
  ];
  users.users.sven.subGidRanges = [
    {
      startGid = 231072;
      count = 65536;
    }
  ];
  users.users.aaron.subUidRanges = [
    {
      startUid = 296608;
      count = 65536;
    }
  ];
  users.users.aaron.subGidRanges = [
    {
      startGid = 296608;
      count = 65536;
    }
  ];

  # Syncthing device name for this host (see services/syncthing/pool.nix).
  services.syncthing.self = "laptop-xps";

  # 16 GiB RAM -> keep browser profiles on disk (psd disabled).
  roles.psd.enable = false;

  # Bootloader — keep 5 generations max to prevent EFI partition fill-up.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.systemd-boot.configurationLimit = 5;

  # Btrfs swapfile on the root filesystem (in addition to zram) as disk-swap overflow.
  swapDevices = [
    {
      device = "/swapfile";
      size = 16384;
    }
  ]; # 16 GiB; adjust to match RAM/disk

  # 16 GiB RAM -> 25% zram (shared default is 50%, sized for >=64 GiB hosts).
  # Keeps page cache RAM free while still giving compressed overflow on top of the swapfile.
  zramSwap.memoryPercent = 25;

  # Trim SSD (NVMe) weekly to keep free-space performance and endurance up.
  services.fstrim.enable = true;

  # DNS: the Tailscale resolver MUST stay first. It is the only resolver that
  # knows the .ts.net MagicDNS names (the peer nix-serve substituters in
  # roles/nix.nix), and glibc treats the first NXDOMAIN as final, so a public
  # resolver ahead of it made every peer name unresolvable. Behind it,
  # Cloudflare Family (1.1.1.3 / 1.0.0.3, blocks malware + adult content) is
  # the fallback. General queries are answered by the tailnet's upstream
  # resolver; to keep family-safe filtering on those too, set the tailnet's
  # custom resolver to 1.1.1.3/1.0.0.3 in the Tailscale admin console.
  # Note: DNS applies machine-wide, not per-user.
  networking.networkmanager.insertNameservers = [
    "100.100.100.100"
    "1.1.1.3"
    "1.0.0.3"
  ];

  # Suspend on lid close. suspend-then-hibernate is NOT enabled because NixOS
  # cannot resume a hibernation image from a btrfs swapfile (no resume_offset
  # support) on this LUKS setup; it would need a dedicated swap partition.
  services.logind.settings.Login.HandleLidSwitch = "suspend";
  systemd.sleep.settings.Sleep = {
    HibernateDelaySec = "1h"; # ready for when a hibernation-capable swap partition is added
  };

  # 16 GiB RAM -> cap concurrent builds to avoid OOM during rebuilds (4 cores/8 threads).
  roles.nix.maxJobs = 4;

  # Bees runs the system-pool instance (roles/bees.nix default) on this host's
  # single btrfs filesystem: / plus the /home and /nix subvolumes (and the
  # legacy /steamlib subvolume, still on the same filesystem). Unlike
  # desktop-leto the per-user Steam libraries live on this one filesystem, so
  # the "/" instance is the one that collapses them and keeps its 1024 MiB
  # index. That locked 1 GiB is too much of a 16 GiB laptop to keep resident
  # all day, so it runs in a scheduled window, with laptop adaptations:
  #
  # - Window 07:00-10:00, not desktop-leto's 02:00-06:00: this laptop sleeps.
  #   journalctl -b on 2026-12-26 showed 59 suspend entries clustered in the
  #   22-23h and 07h hours (s2idle; lid-close suspend), so a 02:00-06:00
  #   window falls entirely inside the sleep and its opener would be skipped
  #   every night (the ExecCondition rejects the timer catch-up on a 07:30
  #   resume). 07:00-10:00 is after the usual wake-up; the calendar start
  #   timer catches up on resume, and the 10:00 stop timer closes it.
  # - acOnly skips the window on battery (ConditionACPower on the opener), so
  #   an unplugged morning spends no battery on dedup; the next morning tries
  #   again.
  roles.bees.schedule = {
    enable = true;
    start = "07:00";
    stop = "10:00";
    acOnly = true;
  };
}
