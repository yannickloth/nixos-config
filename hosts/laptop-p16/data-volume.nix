# /data on laptop-p16: the second LUKS+btrfs volume (nvme0n1p1, fs UUID
# fbaa1e9e-…). This is the NixOS equivalent of hosts/laptop-p16/cachyos/
# automount-data.sh, which is what the current CachyOS install uses.
#
# Why it must exist: podman's graphroot is /data/containers/nicky
# (packages/unsloth-studio/container.nix, option podmanStorageRoot), because
# the ~10 GB Unsloth image does not fit on /. storage.conf is user-wide, so
# when /data is missing every `podman` command fails, not just Studio's unit.
#
# The LUKS keyfile is deliberately NOT in the Nix store: `environment.etc`
# copies text there world-readable, which would publish the key into
# /nix/store. It lives at /etc/luks/data.key instead, created and enrolled once
# per install:
#
#   sudo hosts/laptop-p16/cachyos/automount-data.sh --key-only
#
# That script is host-agnostic in this mode: it only generates the key and adds
# it to a LUKS keyslot, which is exactly what NixOS cannot do declaratively.
# The passphrase slot stays valid as the recovery path, and must stay.
{ lib, ... }:
let
  luksUuid = "bfece090-af9c-4962-89e9-061d799cf864";
in
{
  imports = [ ../../roles/data-volume.nix ];

  # The mount-point preparer (`data-mountpoint`) is on this host too. Round 24
  # corrected the round-18 rationale from the pinned systemd.automount(5):
  # with /data absent, `data.automount` does NOT fail at the missing
  # directory - the generator creates it (DirectoryMode=, default 0755), the
  # very mode this unit would write. What the preparer still buys this host:
  # the named-failure states (a legacy symlink at the path, a non-directory
  # at the path) fail loudly here, before the automount unit meets them;
  # mode determinism; and the ordering edge below. The honest scope (round
  # 21/22 creation-scoped): the directory exists before `data.mount` **and**
  # `data.automount` run - mode 0755 when this unit created it, untouched
  # afterwards. What it cannot guarantee:
  # the case where the volume never mounts at all - no
  # `/etc/luks/data.key` on a fresh install (the `--key-only` enrollment is
  # out-of-band), an absent disk, a cryptsetup finishing after
  # `x-systemd.device-timeout=10s`. tmpfiles `d` rules create parent directories as
  # needed, so in that case `/data/unsloth` and `/data/containers/nicky` land on the
  # SSD **with or without** this unit: the preparer prevents the
  # parents/symlink/file mount-failure classes, not the device-absence one -
  # and not the contamination. Closing the contamination case needs the Studio
  # rules gated on
  # the mount (ops/plans §7), not a mkdir.
  roles.data-volume.mountPoints = [ "/data" ];
  # systemd-cryptsetup-generator reads /etc/crypttab at boot; the identifier is
  # the mapper name CachyOS already uses, so both installs see the same device
  # name. `nofail` keeps a lost key from blocking the boot.
  assertions = [
    {
      # The same LUKS UUID is hardcoded in the CachyOS-side script, which
      # self-selects on /etc/NIXOS and so can never read this module: a drift
      # between the two spellings would silently unlock the wrong container or
      # enroll a keyfile for the wrong one. The assertion is the lockstep.
      assertion = lib.strings.hasInfix luksUuid (lib.readFile ./cachyos/automount-data.sh);
      message = "hosts/laptop-p16: the LUKS UUID in environment.etc.crypttab and the luks_uuid constant in hosts/laptop-p16/cachyos/automount-data.sh must be identical - they are two spellings of the same container.";
    }
  ];

  environment.etc."crypttab".text = ''
    luks-${luksUuid} UUID=${luksUuid} /etc/luks/data.key luks,discard,nofail
  '';

  # By filesystem UUID rather than by mapper path: the mapper only exists after
  # the crypttab unit ran, and systemd resolves the by-uuid node then.
  # automount so a late unlock (or a keyfile created after boot) still resolves
  # on first access instead of leaving an empty /data on /. (Round 23, B-F-5:
  # "first access" includes this host's own boot-time pullers -
  # postgresql.service carries RequiresMountsFor=/data/postgres/18
  # (services/postgresql.nix:114, :145-153) and is required at boot by
  # postgresql.target, and the litellm proxy Requires=postgresql.service
  # (both measured on the HEAD eval) - so with those enabled the volume
  # mounts at boot; the automount's remaining value is the late-unlock and
  # absent-key cases, not an idle-at-boot volume.)
  fileSystems."/data" = {
    device = "/dev/disk/by-uuid/fbaa1e9e-a163-43f7-9ea7-a3ba564e061b";
    fsType = "btrfs";
    options = [
      "noatime"
      "compress=zstd"
      "nofail"
      "x-systemd.automount"
      "x-systemd.device-timeout=10s"
    ];
  };
}
