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
  # by iso-image.nix:918) and throws on a non-normalized path (utils.nix:141),
  # which is the guard this module wants: a mount point whose unit name cannot be
  # derived is an eval error, not a unit that silently orders nothing.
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
        assertion = lib.all (mp: lib.strings.hasPrefix "/" mp) cfg.mountPoints;
        message = "roles.data-volume.mountPoints: every entry must be an absolute path";
      }
    ];

    systemd.services = lib.listToAttrs (
      map (
        mp:
        lib.nameValuePair (lib.strings.removeSuffix ".mount" (mountUnit mp)) {
          description = "Create the ${mp} mount point for the secondary volume";
          after = [ "local-fs-pre.target" ];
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
