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
  # Dedup is a space saving, not a correctness requirement: per-user libraries
  # with duplicate installs are the accepted design (owner's decision,
  # 2026-12-05 - "per-user, as by standard steam; if that needs duplicate
  # installs, then so be it"). On a 465 GiB volume holding four accounts'
  # libraries (130-150 GiB before dedup, ops/plans/
  # 2026-12-04-desktop-leto-data-volume.md §7) it is what keeps the volume
  # feasible: bees is offline and collapses only byte-identical extents, so the
  # capacity that matters is the accounts' combined **unique** data. The off switch is `roles.bees.enable = false`: the instance set is
  # additive (config.services.beesd.filesystems is the mkMerge of the pool half
  # and roles.bees.instances), so declaring no instances still dedups "/".
  #
  # One instance per btrfs filesystem: dedup crosses subvolumes, so subvolumes
  # of one filesystem must not get one instance each
  # (pinned nixpkgs services/misc/bees.nix:27-30). On these hosts /, /home and
  # /nix (plus the legacy /steamlib - a laptop-xps subvolume only, see
  # hosts/laptop-xps/hardware-configuration.nix - and the /home snapshots) are
  # subvolumes of a
  # single filesystem, so one instance covers them all; pointing at "/" is
  # enough because the bees service wrapper works from the filesystem root
  # (it mounts subvolid=5 itself): the installed bees 0.11 output ships `bees`
  # (the daemon, at lib/bees/bees - bin/ holds only `beesd` and the PATH
  # wrapper) and `beesd`, and bin/bees-service-wrapper is a PATH wrapper whose
  # last line execs nixpkgs's own bees-service-wrapper script (a
  # findmnt-capable derivative of upstream's, in the pinned tree at
  # pkgs/by-name/be/bees/bees-service-wrapper), whose do_run mounts the
  # spec's filesystem by subvolid when its mount point is not already a
  # mountpoint ("mountpoint -q "$bees_mntDir" || mount -osubvolid=5 ...",
  # measured at the pinned output, wrapper line 171; do_cleanup lazy-umounts,
  # line 199) - and on this fleet / is mounted as that root anyway
  # (/proc/mounts shows subvolid=5,subvol=/). Round 23 had withdrawn this
  # sentence on a mis-measurement (it greped the Nix PATH-wrapper only, never
  # followed the exec); round 24 restored it, and round 25 corrected two
  # evidence words (the daemon is lib/bees-only, and the exec'd script is
  # nixpkgs's derivative, not upstream's). The one-instance-per-filesystem
  # fact stands on the pinned nixpkgs module above (services/misc/bees.nix:27-30). A host with a second,
  # independent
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

  # The system pool: /, /home and /nix (plus the legacy /steamlib on laptop-xps,
  # the only host that has that subvolume, and the /home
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
  options.roles.bees.enable =
    mkEnableOption "the fleet-wide system-pool deduplication instance (spec \"/\"). Same shape as \
     `roles.postgres.enable`: without a flag, the only way a host stops the pool \
     instance is an override at tier 50 (mkForce), which is what this module used \
     to be - a host that wants no pool instance must then out-force every \
     definition in the file, and the module has no explicit off state."
    // {
      default = true;
    };

  # mkMerge keeps both halves inside the single definition this module declares.
  # The pool half is gated on roles.bees.enable (default true: every host keeps
  # its current behaviour, and a host can now turn it off with one option).
  # A host key named `btrfs` would merge with the system-pool instance (same key
  # in services.beesd.filesystems, same tier) instead of adding to it. The message
  # is single-quoted so the embedded double quotes need no escaping. The thing not
  # to do here is "embed" a slash by joining string literals with `/`:
  # `string / string` is Nix PATH concatenation, so the message stops being a
  # string - that is how this module's message became a path in the first place.
  # nixfmt neither causes nor fixes it, measured with the pinned nixfmt 1.5.0: both
  # spellings format byte-identically and `builtins.typeOf message` is `"string"`.
  config.assertions = [
    {
      assertion = !(config.roles.bees.instances ? "btrfs");
      message = ''roles.bees.instances must not use the key "btrfs": the system-pool instance is declared in services.beesd.filesystems under exactly that key, so an instance named "btrfs" merges with the pool instead of adding to it.'';
    }
  ];

  config.services.beesd.filesystems = mkMerge [
    (mkIf config.roles.bees.enable {
      btrfs = tuning // {
        spec = "/";
      };
    })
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
