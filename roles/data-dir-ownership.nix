# Per-host opt-out for the fleet's /data directory rules.
#
# Why this exists: systemd-tmpfiles' `d` type does not only create a missing
# directory - it *adjusts* mode and ownership of an existing one. The pinned text
# (tmpfiles.d(5), read from
# /run/current-system/sw/share/man/man5/tmpfiles.d.5.gz:207 on desktop-leto):
#
#   d - Create a directory. The mode and ownership will be adjusted if specified.
#
# So a fleet rule for a path whose owner and mode a host unit maintains is a
# standing fight the fleet wins: systemd-tmpfiles-setup.service runs
# After=local-fs.target (measured from this host's
# /etc/systemd/system/systemd-tmpfiles-setup.service), i.e. after the units that
# sit inside the mount chain, so the last writer of the mode is the fleet rule.
# The same holds at activation: tmpfiles re-runs via sysinit-reactivation.target
# before the unit restarts (pinned switch-to-configuration-ng/src/main.rs:2439-2452
# vs switch-to-configuration-ng/src/main.rs:2513-2568), and round 21 closed the
# one unit that broke this rule - the mount-point preparer used to chmod 0755
# its entry at every activation and so land last on a covered mount point at
# switch; its mode write is creation-scoped now (it writes only the directory
# it creates, roles/data-volume.nix).
# On server-nike that reset /data/unsloth and /data/containers/nicky from 2770
# (setgid, group-writable: the Studio-external share, Studio's group access, and
# Studio's podman storage) to the fleet's 0700/0755 nicky:nicky, on every boot.
#
# Change drivers: {D-SYSTEM} - this is base-system policy (how a fleet declares
# its directories), not a service, app, hardware or user concern; the hosts that
# set the option (hosts/server-nike/server-nike.nix) keep their own D-HOST concern
# of which modes those dirs need.
{
  lib,
  ...
}:
{
  options.roles.family-host.hostManagedDataDirs = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    example = [
      "/data/unsloth"
      "/data/containers/nicky"
    ];
    description = ''
      Paths under /data whose ownership and mode a host module maintains itself, in
      a unit ordered inside the mount chain. {option}`systemd.tmpfiles.rules` from
      environments/family-host.nix is skipped for the paths listed here, because
      tmpfiles' `d` type adjusts existing directories and would reset the host's
      mode at every activation. The host is then fully responsible for creating
      them.
    '';
  };
}
