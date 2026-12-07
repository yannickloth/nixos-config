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
_:
let
  # The one place this UUID is written. systemd-cryptsetup names the mapper
  # `luks-<LUKS header UUID>` (the crypttab entry is generated from the device
  # name), so the crypttab key, the fstab device and the device paths the two
  # scripts check are all this one string.
  luksUuid = "af4c506e-4f7f-411d-a678-6f8097104daf";
in
{
  imports = [ ../../roles/data-volume.nix ];
  # Addressed by the LUKS header UUID, never by /dev/sda1, so a cable move or a
  # device-name shuffle cannot break the mount.
  #
  # ONE passphrase prompt at boot is the default (settled round 29 from
  # crypttab(5), `password-cache=` - "Defaults to yes": an interactively
  # entered passphrase is cached in the kernel keyring with a 2.5-minute
  # timeout and reused for the other containers). This host runs systemd
  # stage 1 - boot.initrd.systemd.enable is true by default (pinned nixpkgs
  # system/boot/systemd/initrd.nix:195-196; evaluated true for this host) - and
  # in that path stage 1 writes one crypttab entry per LUKS device with the key
  # field "-" (luksroot.nix:590-611), which systemd-cryptsetup opens per
  # device; the password cache makes the identical passphrase (root, swap and
  # this volume share it per this file's opening comment) a single prompt -
  # provided they really do: the SWAP container's passphrase is not recorded
  # anywhere and was never measured, and a mismatch would fall through to a
  # second prompt per systemd-cryptsetup(8). The earlier three-prompt reading
  # here was wrong.
  #
  # boot.initrd.luks.reusePassphrases is therefore deliberately left alone: it is
  # true by default (`luksroot.nix:679-681`, the `reusePassphrases` option and its
  # `default = true;`) and is inert in the systemd stage-1 path -
  # the module says so itself, "boot.initrd.luks.reusePassphrases has no effect
  # with systemd stage 1" (luksroot.nix:1111), and setting it explicitly is
  # exactly what that assertion rejects (luksroot.nix:1107-1112). A key file
  # (boot.initrd.luks.devices.<name>.keyFile, agenix-decrypted) or a TPM2-enrolled
  # token (systemd-cryptenroll + boot.initrd.systemd.tpm2.enable) removes the
  # single prompt ENTIRELY - each its own decision, not a line here.
  #
  # allowDiscards stays at its default false (`luksroot.nix:802-803`, the
  # `allowDiscards` option and its `default = false;`): TRIM buys
  # nothing on a spinning disk and leaks which blocks are in use.
  boot.initrd.luks.devices."luks-${luksUuid}".device = "/dev/disk/by-uuid/${luksUuid}";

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
    device = "/dev/mapper/luks-${luksUuid}";
    fsType = "btrfs";
    options = [
      "defaults"
      "subvolid=5"
      "noatime"
      "compress=zstd"
      "x-systemd.device-timeout=10s"
    ];
  };

  # The mount point directory is NOT created here: roles/data-volume.nix
  # (imported above) generates it from roles.data-volume.mountPoints. Round 26
  # corrected the mechanism of record: the mount unit creates a missing
  # mount-point leaf itself (pinned systemd.mount(5) Where=), so the
  # preparer's value is the residual classes in that module's header -
  # the symlink/file states (round 27: the unit owns leaf, parents, and 0755
  # mode per mount(5) DirectoryMode=) -
  # not a missing-directory rescue (tmpfiles still runs after local-fs.target,
  # and the device-absence class with no nofail is the fleet's accepted
  # design). The unit that module generates for this mount point is
  # `data-mountpoint` (its name is derived from the mount point via
  # utils.escapeSystemdPath: /data -> data.mount -> data-mountpoint).
  roles.data-volume.mountPoints = [ "/data" ];
}
