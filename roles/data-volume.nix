# The mount-point guarantee for secondary volumes, fleet-wide.
#
# Nothing in nixpkgs creates a `fileSystems.<mp>` mount point: tasks/filesystems.nix
# renders the fstab entry (filesystems.nix:498) and leaves the directory to the
# initrd's fstab parser, which mounts a path it expects to exist. The
# directory-creating mechanism this config does have - systemd.tmpfiles - runs
# *after* the mount units: `systemd-tmpfiles-setup.service` is an upstream unit
# (nixpkgs only lists it, pinned nixos/modules/system/boot/systemd/tmpfiles.nix:
# 230-236), and its own unit file - measured on this host at
# /etc/systemd/system/systemd-tmpfiles-setup.service, a symlink into the systemd
# package - says `After=local-fs.target`, `Before=sysinit.target`,
# `ExecStart=systemd-tmpfiles --create --remove --boot`. (The `tmpfiles.nix`
# block at :253-261 is `systemd-tmpfiles-resetup`, the *switch-time* unit; it is
# the same ordering, not the boot one.) So on a host whose secondary volume's
# mount point does not exist yet, the mount fails on the first boot, and with no
# `nofail` on the entry it takes the boot to emergency mode with it.
#
# That is a property of the mechanism, not of one host, which is why it lives
# here. desktop-leto hit it first (ops/plans/2026-12-04-desktop-leto-data-volume.md);
# laptop-hera (hosts/laptop-hera/hardware-configuration.nix:80-85) and server-nike
# (hosts/server-nike/server-nike.nix + its hardware-configuration.nix:111) declare
# `/data` the same way, and neither has `nofail` - laptop-hera's options are
# `[ "compress=zstd" "noatime" ]`, server-nike's `[ "compress=zstd" "noatime" ]` on
# device `/dev/mapper/data` (both measured by eval), so a first boot without the
# directory, or without the disk, takes each host to emergency mode. Their
# directories exist today, so this is latent until a fresh install - and it is
# applied, not deferred: both hosts import this module with
# `roles.data-volume.mountPoints = [ "/data" ]` (hosts/laptop-hera/laptop-hera.nix:30
# `roles.data-volume.mountPoints` at :133, hosts/server-nike/server-nike.nix:29 and
# :186; evaluated -
# `data-mountpoint` exists on desktop-leto, laptop-hera and server-nike, and on
# neither of the two hosts without a `/data` mount).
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
  # by iso-image.nix:918). Its exact behaviour, measured against the pinned source
  # with these inputs: /data -> data; /data/, //data, /data/. -> data (leading,
  # trailing and duplicate slashes and "." components are NORMALIZED); "/", "//"
  # and "///" -> "-" (the root filesystem); /data-x -> data\x2dx and /.hidden ->
  # \x2ehidden (dash and leading dot are hex-escaped, which is systemd's own
  # spelling, so those paths are legal here); "/data/.." and "/.." -> throw
  # (utils.nix:141, the only throw).
  mountUnit = mp: "${utils.escapeSystemdPath mp}.mount";

  # Canonical spelling: absolute, with no empty component (no trailing or
  # duplicate "/") and no "." or ".." component. Exactly the spellings
  # escapeSystemdPath collapses are what this rules out, and the guard has to
  # rule them out on the input, not on the escaped name:
  #   - the all-slash spellings escape to "-", so `/` in any spelling would make
  #     this module build `-mountpoint` and order it before `-.mount`, chmod 0755
  #     on the root filesystem;
  #   - /data/ and /data/. both escape to "data", so two entries can name one
  #     mount point, and listToAttrs keeps only the last - a preparer silently
  #     lost. Canonical paths are unique, so uniqueness follows from it.
  # Measured against the round-trip test this replaces: "/" + unescape(escape mp)
  # == mp accepts "//" (escapes to "-", rebuilds to "//") and rejects /data-x and
  # /.hidden, i.e. it is wrong in both directions.
  isCanonicalMountPoint =
    mp:
    lib.strings.hasPrefix "/" mp
    && lib.filter (p: p == "" || p == "." || p == "..") (lib.tail (lib.splitString "/" mp)) == [ ];
in
{
  options.roles.data-volume.mountPoints = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    example = [ "/data" ];
    description = ''
      Mount points of secondary volumes declared in config.fileSystems whose
      directory must exist before their mount unit runs. Canonical absolute
      paths: no trailing or duplicate "/", no "." or ".." component, never "/".
    '';
  };

  config = lib.mkIf (cfg.mountPoints != [ ]) {
    assertions = [
      {
        assertion = lib.all isCanonicalMountPoint cfg.mountPoints;
        message = ''roles.data-volume.mountPoints: every entry must be a canonical absolute path - no trailing or duplicate "/", no "." or ".." component, and never "/" in any spelling (this unit chmods 0755 its target, and the root filesystem is mounted by the system units already).'';
      }
      {
        assertion =
          lib.length (lib.unique (map utils.escapeSystemdPath cfg.mountPoints)) == lib.length cfg.mountPoints;
        message = "roles.data-volume.mountPoints: two entries produce the same unit name. With canonical paths this means the same mount point is listed twice, and systemd.services is built with listToAttrs - the last entry wins and the other preparer is silently lost.";
      }
      {
        # The unit-name shape the canonical test allows is not a *shell-safe* shape:
        # systemd runs a Type=oneshot script through /bin/sh, and a "mount point"
        # like `/data;reboot` passes a path-shape test and reaches the script
        # verbatim. Measured with the pinned escapeSystemdPath: it escapes `;` and
        # space for the UNIT NAME (to \x3b, \x20) and says nothing about the
        # script. So the script escapes the argument, and this assertion keeps the
        # option to characters no mount point needs: letters, digits, _ . - + @ /.
        assertion = lib.all (mp: builtins.match "^[A-Za-z0-9_./+@-]+$" mp != null) cfg.mountPoints;
        message = ''roles.data-volume.mountPoints: every entry must contain only letters, digits and the characters "_", ".", "-", "+", "@" and "/". A space, ";", "$", "&", "|", "(", a quote or a backtick makes the path a shell construct: systemd runs the preparer's Type=oneshot script through /bin/sh as root before local-fs.target. The script escapes its argument as well - this assertion is the belt, the escape is the braces.'';
      }
    ];

    systemd.services = lib.listToAttrs (
      map (
        mp:
        lib.nameValuePair "${utils.escapeSystemdPath mp}-mountpoint" {
          description = "Create the ${mp} mount point for the secondary volume";
          # local-fs-pre.target is the ordering that matters: the unit must run
          # after the fs tree exists and before its own mount unit. The explicit
          # systemd-remount-fs.service is redundant by transitivity - that unit is
          # `Before=local-fs-pre.target local-fs.target` with
          # `DefaultDependencies=no` (measured on this host's
          # /etc/systemd/system/systemd-remount-fs.service) - kept as a statement of
          # intent. It is not an ordering hazard: this unit has no
          # `After=local-fs.target`, and `systemd-analyze verify` reports no ordering
          # problem for the generated unit with or without that line (exit 0).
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
          # escapeShellArg, not bare interpolation: see the charset assertion.
          # This runs at every boot and every activation, not only when the
          # directory is missing: `chmod 0755` is unconditional, so the mount
          # point's mode is a declared value - chmodding /data by hand is undone
          # at the next boot, and a mode that should stick belongs in this module
          # (the per-directory modes follow the same rule as tmpfiles rules).
          script = ''
            ${pkgs.coreutils}/bin/mkdir -p ${lib.strings.escapeShellArg mp}
            ${pkgs.coreutils}/bin/chmod 0755 ${lib.strings.escapeShellArg mp}
          '';
        }
      ) cfg.mountPoints
    );
  };
}
