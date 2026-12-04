# The spare game HDD on desktop-leto: Samsung Spinpoint F1 HD502IJ, 465 GiB,
# 7200 RPM, CMR (no SMR write-stall). /dev/sda1 is LUKS2 (header UUID
# af4c506e-…) over btrfs (fs UUID c93aa488-…, label "data"), sharing the
# system volume's passphrase.
#
# Why it is declared here and not in ./hardware-configuration.nix: that file is
# `nixos-generate-config` output and says "Do not modify this file!", and a
# re-run of the generator would silently drop this mount. Same shape as
# hosts/laptop-p16/data-volume.nix.
#
# Mount point: /data, which is what the second volume is called on the hosts
# that have one (laptop-p16, laptop-hera, server-nike). This is a general data
# volume, not a games-only volume: the game library layout lives in it
# (hosts/desktop-leto/desktop-leto.nix), and service data may join it later.
#
# Precondition, and the reason this mount was not written first: on this host
# /data held live service data on the root filesystem — a PostgreSQL 18 cluster
# in /data/postgres, the podman graphroot in /data/containers, Unsloth model
# data in /data/unsloth. Mounting a filesystem over /data hides everything
# already in that directory. Those three are therefore switched off on this host
# (roles.postgres.enable = false; unsloth-studio disabled for nicky) and their
# directories are now created by environments/family-host.nix only when the
# matching service is on, so they do not reappear on this volume.
#
# A Proton prefix must never live on a *shared* directory — see games/steam.nix
# and the per-account layout in desktop-leto.nix.
{ pkgs, ... }: {
  # Addressed by the LUKS header UUID, never by /dev/sda1, so a cable move or a
  # device-name shuffle cannot break the mount.
  #
  # No extra boot prompt: boot.initrd.luks.reusePassphrases is true by default
  # (nixpkgs system/boot/luksroot.nix:679-693) and applies to the scripted
  # initrd this host uses (boot.initrd.systemd.enable is unset, so the
  # "no effect with systemd stage 1" assertion at luksroot.nix:1110 does not
  # apply). allowDiscards stays at its default false (luksroot.nix:802): TRIM
  # buys nothing on a spinning disk and leaks which blocks are in use.
  boot.initrd.luks.devices."luks-af4c506e-4f7f-411d-a678-6f8097104daf".device =
    "/dev/disk/by-uuid/af4c506e-4f7f-411d-a678-6f8097104daf";

  # subvolid=5 is the btrfs fs-tree root: it exists on every btrfs by
  # definition, while subvol=@ exists only if an installer created a subvolume
  # literally named "@". Mounting the fs-tree root therefore cannot be broken by
  # this disk's subvolume layout, and it exposes every subvolume as a directory,
  # which is what the tmpfiles `v` rules in desktop-leto.nix create them through.
  #
  # Always mounted, and not unmountable by non-admins: `defaults` implies `auto`
  # (nixpkgs tasks/filesystems.nix:134-135) and adds no user/users/userspace, so
  # the entry lands in /etc/fstab (filesystems.nix:519), systemd-fstab-generator
  # makes a system-manager data-games.mount unit, and unmounting it requires
  # root/polkit admin. nofail, noauto and x-systemd.automount are deliberately
  # absent — hosts/laptop-p16/data-volume.nix uses them because a *keyfile* can
  # be missing; here the passphrase is the one already typed for the root
  # volume, so a missing disk is a hardware fault that must surface as a boot
  # failure rather than a silently empty /data/games. The device timeout bounds
  # that wait on a ~2008-era spindle.
  fileSystems."/data" = {
    device = "/dev/mapper/luks-af4c506e-4f7f-411d-a678-6f8097104daf";
    fsType = "btrfs";
    options = [
      "defaults"
      "subvolid=5"
      "noatime"
      "compress=zstd"
      "x-systemd.device-timeout=10s"
    ];
  };

  # The mount point itself, created before the mount unit runs.
  #
  # Nothing in nixpkgs creates a fileSystems mount point (tasks/filesystems.nix
  # only renders the fstab entry), and the directory-creating mechanism this
  # config does have - systemd.tmpfiles - runs After=local-fs.target, i.e. after
  # data.mount has already been attempted. On a host where /data does not exist
  # yet, that means the mount fails on the first boot, and with no nofail on the
  # entry it takes the boot to emergency mode with it.
  #
  # So the mount point is prepared by a oneshot ordered before local-fs.target,
  # operating on the root filesystem (which is what the mount point lives on -
  # the mount covers it afterwards). mkdir -p makes it existence-gated: a no-op
  # once the directory is there. DefaultDependencies=off keeps this unit out of
  # the sysinit transaction it would otherwise pull in from below the target it
  # is ordered before.
  systemd.services.data-mountpoint = {
    description = "Create the /data mount point for the secondary volume";
    after = [ "local-fs-pre.target" ];
    before = [
      "local-fs.target"
      "data.mount"
    ];
    wantedBy = [ "local-fs.target" ];
    unitConfig.DefaultDependencies = false;
    serviceConfig.Type = "oneshot";
    script = ''
      ${pkgs.coreutils}/bin/mkdir -p /data
      ${pkgs.coreutils}/bin/chmod 0755 /data
    '';
  };
}
