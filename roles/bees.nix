{
  lib,
  config,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.roles.bees;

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

  # ExecCondition guard for the scheduled window: exits 0 inside [start, stop)
  # local time, exits 1 outside. A calendar timer that elapsed while the
  # machine was suspended fires on resume (systemd.timer(5): calendar timers
  # catch up after resume), so without this guard a resume at noon would open
  # the window at noon. Handles a window that wraps midnight (start > stop).
  windowGuard = pkgs.writeShellScript "beesd-window-guard" ''
    set -eu
    hhmm() {
      h=''${1%%:*}
      m=''${1#*:}
      echo $((10#$h * 60 + 10#$m))
    }
    # One date call: two calls could straddle a minute boundary and pair the
    # old hour with the new minute (e.g. 01:59 -> 01:00 or 02:59).
    hhmm_now=$(${pkgs.coreutils}/bin/date +%H%M)
    h=''${hhmm_now%??}
    m=''${hhmm_now#??}
    now=$((10#$h * 60 + 10#$m))
    start=$(hhmm "$1")
    stop=$(hhmm "$2")
    if [ "$start" -le "$stop" ]; then
      [ "$now" -ge "$start" ] && [ "$now" -lt "$stop" ]
    else
      [ "$now" -ge "$start" ] || [ "$now" -lt "$stop" ]
    fi
  '';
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
  # Optional scheduled window: instead of running always (wantedBy
  # multi-user.target, pinned nixpkgs services/misc/bees.nix:128), the
  # instances are started by a timer at `start` and stopped by a timer at
  # `stop`. This exists for hosts where the locked hash table
  # (LimitMEMLOCK/MemoryMin = hashTableSizeMB, pinned nixpkgs
  # services/misc/bees.nix:124-125) is a real
  # share of RAM: the table is loaded and mlocked at startup whatever the
  # scan state, so it costs that memory 24/7 as an always-on daemon, and
  # stopping the daemon reclaims it. Scheduling is safe for bees' own state:
  # beescrawl.dat is checkpointed every 15 min and beeshash.dat is flushed on
  # SIGTERM (upstream docs/how-it-works.md), so a clean stop persists progress
  # and the next start resumes incrementally instead of rescanning all data.
  # Both units stay stock; the start is a launcher service so a manual
  # `systemctl start beesd@<name>` still works outside the window.
  options.roles.bees.schedule = {
    enable = mkEnableOption "the scheduled bees window (start/stop timers instead of boot start)";

    start = mkOption {
      type = types.strMatching "[01][0-9]:[0-5][0-9]|2[0-3]:[0-5][0-9]";
      default = "02:00";
      description = "Local time (HH:MM) at which the window opens.";
    };

    stop = mkOption {
      type = types.strMatching "[01][0-9]:[0-5][0-9]|2[0-3]:[0-5][0-9]";
      default = "06:00";
      description = "Local time (HH:MM) at which the window closes (SIGTERM: bees flushes its hash table).";
    };

    acOnly = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Only open the window when AC power is connected (ConditionACPower on
        the opener). For battery-powered hosts: a window missed on battery is
        skipped, the next scheduled window tries again.
      '';
    };
  };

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
    {
      assertion = !cfg.schedule.enable || cfg.schedule.start != cfg.schedule.stop;
      message = "roles.bees.schedule.start and .stop must differ: equal times open and close the window at the same instant, so no instance would ever run.";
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

  # Scheduled mode: drop the boot start (mkForce over the nixpkgs definition)
  # and add per-instance window opener/closer services + timers. The opener is
  # a separate oneshot unit so the ExecCondition window guard only applies to
  # timer openings, not to a manual systemctl start of the beesd instance.
  # Persistent=true on the START timer only: a machine powered off (not
  # suspended) at the start time gets the opener on the next boot, and the
  # guard still rejects the catch-up when the boot is outside the window.
  # The stop timer stays non-persistent: a powered-off machine has no daemon
  # to stop, and letting it catch up after a long power-off could race an
  # in-window start at boot. (A suspend keeps timers active, so both timers
  # still catch up on resume.)
  config.systemd.services = mkIf cfg.schedule.enable (mkMerge [
    (mapAttrs' (
      name: _:
      nameValuePair "beesd@${name}" {
        wantedBy = mkForce [ ];
      }
    ) config.services.beesd.filesystems)

    (mapAttrs' (
      name: _:
      nameValuePair "beesd-${name}-start" {
        description = "Open the bees dedup window (${name})";
        unitConfig = optionalAttrs cfg.schedule.acOnly {
          ConditionACPower = true;
        };
        serviceConfig = {
          Type = "oneshot";
          ExecCondition = "${windowGuard} ${cfg.schedule.start} ${cfg.schedule.stop}";
          ExecStart = "${pkgs.systemd}/bin/systemctl start beesd@${name}.service";
        };
      }
    ) config.services.beesd.filesystems)

    (mapAttrs' (
      name: _:
      nameValuePair "beesd-${name}-stop" {
        description = "Close the bees dedup window (${name})";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${pkgs.systemd}/bin/systemctl stop beesd@${name}.service";
        };
      }
    ) config.services.beesd.filesystems)
  ]);

  config.systemd.timers = mkIf cfg.schedule.enable (mkMerge [
    (mapAttrs' (
      name: _:
      nameValuePair "beesd-${name}-start" {
        description = "Open the bees window (${name}) at ${cfg.schedule.start}";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "*-*-* ${cfg.schedule.start}:00";
          Persistent = true;
          Unit = "beesd-${name}-start.service";
        };
      }
    ) config.services.beesd.filesystems)

    (mapAttrs' (
      name: _:
      nameValuePair "beesd-${name}-stop" {
        description = "Close the bees window (${name}) at ${cfg.schedule.stop}";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "*-*-* ${cfg.schedule.stop}:00";
          Unit = "beesd-${name}-stop.service";
        };
      }
    ) config.services.beesd.filesystems)
  ]);
}
