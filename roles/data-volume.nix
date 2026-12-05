# The mount-point guarantee for secondary volumes, fleet-wide.
#
# Nothing in nixpkgs creates a `fileSystems.<mp>` mount point: tasks/filesystems.nix
# renders the fstab entry (filesystems.nix:498) and leaves the directory to the
# initrd's fstab parser, which mounts a path it expects to exist. The
# directory-creating mechanism this config does have - systemd.tmpfiles - runs
# After=local-fs.target (tmpfiles.nix:253-261), i.e. after the mount unit has
# already been attempted. So on a host whose secondary volume's mount point does
# not exist yet, the mount fails on the first boot, and with no `nofail` on the
# entry it takes the boot to emergency mode with it.
#
# That is a property of the mechanism, not of one host, which is why it lives
# here. desktop-leto hit it first (ops/plans/2026-12-04-desktop-leto-data-volume.md);
# laptop-hera (hosts/laptop-hera/hardware-configuration.nix) and server-nike
# (hosts/server-nike/hardware-configuration.nix) declare `/data` the same way - in
# the generated file, with no `nofail` - so they carry the same latent first-boot
# failure. Their `/data` directories exist today, so nothing breaks until a fresh
# install; the one-line import for each is a recorded follow-up (plan §7), not
# something this change applies to two hosts unasked.
#
# What this module does NOT do: it never declares the mount, its device, its
# filesystem type, its options, a LUKS mapping, a subvolume layout, tmpfiles rules,
# a scrub schedule, a dedup instance or an automount. All of that stays
# host-local, because that is where those facts live - the laptops' game libraries
# are in $HOME, so nothing about the game layout travels here.
{
  config,
  lib,
  utils,
  pkgs,
  ...
}:
let
  cfg = config.roles.data-volume;

  # The unit name the systemd-fstab-generator will make for this mount point,
  # from systemd's own path rule (unit(5)): "/" becomes "-" and leading/trailing/
  # duplicate "/" are dropped, so /data -> data.mount. nixpkgs implements exactly
  # that rule in nixos/lib/utils.nix:106-155 (escapeSystemdPath, used the same way
  # by iso-image.nix:918). Its exact behaviour, measured: trailing, leading and
  # duplicate slashes are NORMALIZED (so /data/ and /data//x are accepted and
  # become data and data-x), and it throws only on `..` components and on a
  # relative path that reduces to nothing (utils.nix:141). The guard this module
  # needs is therefore its own assertion below - absolute paths, never "/" -
  # because a unit named `-mountpoint` ordered before `-.mount` would chmod 0755
  # the root filesystem.
  mountUnit = mp: "${utils.escapeSystemdPath mp}.mount";
in
{
  options.roles.data-volume.mountPoints = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    example = [ "/data" ];
    description = ''
      Mount points of secondary volumes declared in config.fileSystems whose
      directory must exist before their mount unit runs. Absolute paths only.
    '';
  };

  config = lib.mkIf (cfg.mountPoints != [ ]) {
    assertions = [
      {
        # Canonical spelling, checked against the escaped form: mp must equal
        # "/" + (escaped name with "-" back to "/"). escapeSystemdPath normalizes
        # leading, trailing and duplicate slashes and "." components, so /data/,
        # //data and /data/. all escape to "data" - a plain "is absolute" test
        # accepts them, and the "/" spellings escape to "-", exactly the target
        # this unit must never touch: `-mountpoint` ordered before `-.mount` would
        # chmod 0755 the root filesystem. Canonicality also makes the names unique,
        # which matters because listToAttrs keeps only the last entry of a duplicate
        # name: a colliding entry silently loses its preparer.
        assertion = lib.all (
          mp: mp == "/" + lib.strings.replaceStrings [ "-" ] [ "/" ] (utils.escapeSystemdPath mp)
        ) cfg.mountPoints;
        message = ''roles.data-volume.mountPoints: entries must be absolute and canonically spelled - no trailing/duplicate slashes, no "." components, nothing escapeSystemdPath normalizes to a shorter path or to "-", and unique after escaping. Note: this message is a single-quoted Nix string on purpose - with escaped double quotes inside, nixfmt rewrites the literal as `a / b`, which is PATH concatenation, so the message stops being a string.'';
      }
    ];

    systemd.services = lib.listToAttrs (
      map (
        mp:
        lib.nameValuePair "${utils.escapeSystemdPath mp}-mountpoint" {
          description = "Create the ${mp} mount point for the secondary volume";
          after = [
            "local-fs-pre.target"
            "systemd-remount-fs.service"
          ];
          before = [
            "local-fs.target"
            (mountUnit mp)
          ];
          wantedBy = [ "local-fs.target" ];
          unitConfig.DefaultDependencies = false;
          serviceConfig.Type = "oneshot";
          script = ''
            ${pkgs.coreutils}/bin/mkdir -p ${mp}
            ${pkgs.coreutils}/bin/chmod 0755 ${mp}
          '';
        }
      ) cfg.mountPoints
    );
  };
}
