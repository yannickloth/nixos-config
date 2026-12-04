{ lib, config, ... }:

with lib;

let
  # One tuning block for every instance: index size, log level and the
  # load-average target are fleet-wide choices, so a retune is a single edit
  # here. Host modules declare only which filesystem to dedup.
  tuning = {
    hashTableSizeMB = 1024; # 1 GiB RAM; 16 KiB extents, plenty for game data
    verbosity = "warning";
    # Be gentle: these machines are used interactively while bees runs.
    extraOptions = [
      "--loadavg-target"
      "5.0"
    ];
  };
in
{
  # Block-level btrfs deduplication (bees). Game libraries are per Linux user
  # (games/steam.nix: a shared library breaks Proton prefixes), so each account
  # keeps its own copy and bees collapses the identical data back to one copy
  # in the background, without Steam or Wine noticing.
  #
  # One instance per btrfs filesystem: dedup crosses subvolumes, so subvolumes
  # of one filesystem must not get one instance each
  # (pinned nixpkgs services/misc/bees.nix:27-30). On these hosts /, /home and
  # /nix (plus the legacy /steamlib and the /home snapshots) are subvolumes of a
  # single filesystem, so one instance covers them all; pointing at "/" is
  # enough because the bees service wrapper works from the filesystem root
  # (it mounts subvolid=5 itself), and on this fleet / is mounted as that root -
  # /proc/mounts shows subvolid=5,subvol=/. A host with a second, independent
  # filesystem (desktop-leto's data HDD) adds one entry with its own spec.
  #
  # The tuning below is deliberately declared once, here: every instance uses
  # the same index size, log level and load-average target, so a retune is a
  # single edit. Host modules declare only which filesystem to dedup
  # (`roles.bees.instances.<name>.spec`), which is host-specific by nature.
  options.roles.bees.instances = mkOption {
    type = types.attrsOf (
      types.submodule {
        options = {
          spec = mkOption {
            type = types.str;
            description = ''
              How to identify this btrfs filesystem, in a form {command}`findmnt`
              accepts: a bare mount point (systemd then starts the daemon only
              after it is mounted) or a `key=value` pair such as
              `LABEL=data`. One instance per independent filesystem.
            '';
            example = "/data";
          };
          hashTableSizeMB = mkOption {
            type = types.int;
            default = tuning.hashTableSizeMB;
            apply =
              v:
              throwIfNot (
                lib.mod v 16 == 0
              ) "roles.bees.instances.<name>.hashTableSizeMB must be a multiple of 16" v;
            # lib.mod, not `v mod 16`: Nix has no mod operator, and with `lib` in
            # scope `v mod 16` parses as ((v mod) 16) — applying an integer.
            # Keep defaultText in step with `tuning` (it is documentation, and
            # nixpkgs renders it verbatim in the manpage).
            defaultText = literalExpression "1024";
            description = ''
              Index size per instance, in MiB (must be a multiple of 16).
              1 GiB covers 16 KiB extents, which is plenty for game data: a
              4 GiB index would recognise 4 KiB extents.
            '';
          };
          verbosity = mkOption {
            type = types.enum [
              "emerg"
              "alert"
              "crit"
              "err"
              "warning"
              "notice"
              "info"
              "debug"
            ];
            default = tuning.verbosity;
            description = "Log level for the instance's systemd journal output.";
          };
          extraOptions = mkOption {
            type = types.listOf types.str;
            default = tuning.extraOptions;
            defaultText = literalExpression ''[ "--loadavg-target" "5.0" ]'';
            description = ''
              Extra {command}`bees` arguments. The load-average target keeps the
              daemon gentle: these machines are used interactively while it runs.
            '';
          };
        };
      }
    );
    default = { };
    example = literalExpression ''
      {
        hdd.spec = "/data";   # a second, independent btrfs filesystem
      }
    '';
    description = ''
      Extra btrfs filesystems to deduplicate, one instance each, on top of the
      system pool instance this module always declares. Adding a key here does
      not replace that instance.
    '';
  };

  # The system pool: /, /home and /nix (plus the legacy /steamlib and the /home
  # snapshots) are subvolumes of one filesystem, so one instance covers them.
  #
  # Declared as a definition, not as the option's default. Measured on the pinned
  # lib (attrsOf-submodule option with default { a.spec = "/"; }, plus a host
  # definition of one key): with a plain definition (no override, tier 100), with
  # mkDefault (1000), with mkForce (50) and with mkOptionDefault (1500) the result
  # is { b } alone - the option default is superseded, never merged. Definitions merge only
  # with each other inside one tier, and merging keeps the numerically lowest tier
  # (lib/modules.nix:1409-1455), while the option default is injected as an
  # mkOptionDefault at tier 1500 (lib/modules.nix:1131, :1587): nothing at tier
  # <= 1500 lets it survive, so it is used only when nothing at all is defined.
  # In other words: had the "/" instance been the option default, desktop-leto's
  # hdd entry would have silently stopped deduplicating its own system pool.
  #
  # mkMerge keeps both halves inside the single definition this module declares.
  config.services.beesd.filesystems = mkMerge [
    {
      btrfs = tuning // {
        spec = "/";
      };
    }
    (mapAttrs (_: i: {
      inherit (i)
        spec
        hashTableSizeMB
        verbosity
        extraOptions
        ;
    }) config.roles.bees.instances)
  ];
}
