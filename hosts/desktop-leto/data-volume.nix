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
# that have one (laptop-p16, laptop-hera, server-nike). It holds the game
# library layout declared in hosts/desktop-leto/desktop-leto.nix.
#
# Precondition, and the reason this mount was not written first: on this host
# /data held live service data on the root filesystem — a PostgreSQL 18 cluster
# in /data/postgres, the podman graphroot in /data/containers, Unsloth model
# data in /data/unsloth. Mounting a filesystem over /data hides everything
# already in that directory: the files are not deleted, they are unreachable
# while the mount is up, and `umount /data` as root reveals them again. Those
# three are therefore switched off on this host (roles.postgres.enable = false;
# unsloth-studio disabled for nicky) and their directories are now created by
# environments/family-host.nix only when the matching service is on, so they do
# not reappear on this volume. Disabling a service does not move its data: the
# live cluster is stopped and moved out of the mount point before the switch,
# which is stage 1 of ops/plans/2026-12-04-desktop-leto-data-volume.md
# (scripts/data-volume-prepare.sh).
#
# A Proton prefix must never live on a *shared* directory — see games/steam.nix
# and the per-account layout in desktop-leto.nix.
{ pkgs, ... }: {
  # Addressed by the LUKS header UUID, never by /dev/sda1, so a cable move or a
  # device-name shuffle cannot break the mount.
  #
  # Expect THREE passphrase prompts at boot, not one. This host runs systemd
  # stage 1 - boot.initrd.systemd.enable is true by default (pinned nixpkgs
  # system/boot/systemd/initrd.nix:195-196; evaluated true for this host) - and
  # in that path stage 1 writes one crypttab entry per LUKS device with the key
  # field "-" (luksroot.nix:590-611) and lets systemd-cryptsetup open each of
  # them on its own. So the same passphrase is typed once per volume: root,
  # swap and this one.
  #
  # boot.initrd.luks.reusePassphrases is therefore deliberately left alone: it is
  # true by default (luksroot.nix:679) and is inert in the systemd stage-1 path -
  # the module says so itself, "boot.initrd.luks.reusePassphrases has no effect
  # with systemd stage 1" (luksroot.nix:1111), and setting it explicitly is
  # exactly what that assertion rejects (luksroot.nix:1107-1112). If one prompt
  # is wanted, the supported stage-1 answers are a key file
  # (boot.initrd.luks.devices.<name>.keyFile, agenix-decrypted) or a TPM2-enrolled
  # token (systemd-cryptenroll + boot.initrd.systemd.tpm2.enable) - each its own
  # decision, not a line here.
  #
  # allowDiscards stays at its default false (luksroot.nix:802): TRIM buys
  # nothing on a spinning disk and leaks which blocks are in use.
  boot.initrd.luks.devices."luks-af4c506e-4f7f-411d-a678-6f8097104daf".device =
    "/dev/disk/by-uuid/af4c506e-4f7f-411d-a678-6f8097104daf";

  # subvolid=5 is the btrfs fs-tree root: it exists on every btrfs by
  # definition, while subvol=@ exists only if an installer created a subvolume
  # literally named "@". Mounting the fs-tree root therefore cannot be broken by
  # this disk's subvolume layout, and it exposes every subvolume as a directory,
  # which is what the tmpfiles `v` rules in desktop-leto.nix create them through.
  # tmpfiles.d(5) states `v`'s precondition as "the root directory / is itself a
  # subvolume", which holds on this fleet (/ mounts subvolid=5,subvol=/), and the
  # path it creates must be on a filesystem that supports subvolumes - satisfied
  # here by this mount. If either fails, `v` silently makes a plain directory,
  # which is why the post-boot check is `btrfs subvolume list /data`.
  #
  # Always mounted, and not unmountable by an ordinary user: `defaults` in an
  # fstab entry means the entry is mounted by fstab(5)/systemd-fstab-generator
  # and carries no user/userspace option (fstab(5), mount(8)); the option list
  # here is `defaults` plus btrfs options only, and filesystems.nix:498 writes it
  # to /etc/fstab, so systemd makes a system-manager data.mount unit required by
  # local-fs.target, and unmounting it requires root/polkit admin.
  # nofail, noauto and x-systemd.automount
  # are deliberately absent - hosts/laptop-p16/data-volume.nix uses them because a
  # *keyfile* can be missing; here the passphrase is the one typed for this volume
  # at boot, so a missing disk is a hardware fault that must surface as a boot
  # failure rather than a silently empty /data. The device timeout bounds that
  # wait on a ~2008-era spindle. btrfs skips the fsck pass (fsToSkipCheck,
  # filesystems.nix:260-267, btrfs at :267), which is why the entry ends in the `0 0` seen in fstab.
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
