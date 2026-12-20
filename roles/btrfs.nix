# Btrfs filesystem improvements — applied to every host (all five use btrfs).
#
# Two things to know:
#
# 1. TRIM: already covered by nixpkgs. services.fstrim is enabled by
#    default and runs the weekly systemd-fstrim.timer, which trims every
#    mounted filesystem that supports it. We deliberately do NOT add
#    discard=async to the mount options: there is no generic way to
#    inject options into "all btrfs mounts" (a fileSystems definition
#    reading config.fileSystems is infinite recursion), and continuous
#    discard is not recommended on server btrfs (write amplification) —
#    the weekly fstrim is the standard practice.
#
# 2. Scrub: weekly auto-scrub to detect and correct silent bit rot.
#    NixOS' built-in default for services.btrfs.autoScrub.fileSystems covers every
#    btrfs mount point, deduplicated per device (pinned
#    tasks/filesystems/btrfs.nix:128-146) - but it is a `mkDefault` (tier 1000), so
#    a plain assignment anywhere overrides it. Both generated
#    hardware-configuration.nix files carry one: laptop-hera
#    `services.btrfs.autoScrub.fileSystems = [ "/" ]` (:111-117, the value at :116)
#    and laptop-p16 (:96-102, at :101). Those hosts scrubbed their root filesystem
#    only, and their LUKS /data btrfs was never scrubbed at all - exactly the class
#    of gap a hand-maintained per-host list reproduces the day a host gains a
#    volume. So the list is computed here with `mkForce` (tier 50, which beats the
#    generated plain assignment) from `config.fileSystems` itself, and no host
#    declares one.
#
#    26.05 has NO per-mount `fileSystems.<mp>.btrfs.autoScrub` option (the pinned
#    tree declares only `services.btrfs.autoScrub`), and nixos-generate-config
#    emits no autoScrub at all, measured in nixos-generate-config.pl:354, the only
#    `push @attrs, "services…"` in that file (`services.xserver.videoDrivers`), plus
#    the `services.xserver.enable = true;` the X-server template writes
#    (nixos-generate-config.pl:632-640). Nothing in
#    either path emits an autoScrub setting. So the blocks in the two generated
#    files are hand edits inside "Do not modify" files - and a re-run of
#    generate-config writes a file without them, which is what makes a
#    hand-maintained list over a generated file unsafe to depend on.
#
#    What the computed list skips: a mount declared with `x-systemd.automount`
#    (laptop-p16's /data). Its scrub service carries RequiresMountsFor, so the
#    weekly timer would force a LUKS unlock and a disk spin-up on a laptop, and
#    nixpkgs gives every scrub service `conflicts = [ sleep.target ]` with an
#    ExecStop that cancels the scrub (:183-186, :201-203) - so a 465 GiB scrub on
#    a machine that suspends starts over every week and finishes never. (Round
#    23, B-F-5, honesty about "parked": on laptop-p16 the volume is not idle
#    at boot anyway - the repo's own units pull the mount eagerly.
#    `postgresql.service` carries RequiresMountsFor=/data/postgres/18 with
#    the repo's dataDir (services/postgresql.nix:114, :145-153; pinned
#    services/databases/postgresql.nix:862) and is required at boot by
#    `postgresql.target` (wanted by multi-user.target, pinned lines 742-747), and
#    p16's litellm proxy additionally Requires=postgresql.service (measured
#    on the HEAD eval). The skip's value is that the weekly TIMER is no
#    additional puller, and the suspend-cancel issue above stands on its
#    own.) On those
#    hosts the early-warning pair is smartctl plus the volume's own health checks.
#    The two hatches, in the two directions: roles.btrfs.autoScrub.extraFileSystems
#    adds a target the rule skips (accepting that the timer then pulls its mount),
#    roles.btrfs.autoScrub.skipFileSystems drops a computed one (mkForce owns the
#    list, so a host has no other in-tree way to shrink it).
#
#    So a layout with several subvolumes on one disk (e.g. /, /home, /nix) is
#    scrubbed exactly once. We only enable the service, pick the schedule and fix
#    the coverage; overriding fileSystems with all mount points would scrub each
#    device once per subvolume.
{
  config,
  lib,
  utils,
  ...
}:

with lib;

let
  cfg = config.btrfs.role;
in
{
  options.btrfs.role = {
    enable = mkEnableOption "btrfs filesystem improvements" // {
      default = true;
    };

    # btrfs auto-scrub reads all data and metadata to detect and correct
    # silent bit rot. Runs weekly by default.
    autoScrub.enable = mkEnableOption "btrfs auto-scrub" // {
      default = true;
    };
    autoScrub.interval = mkOption {
      type = types.str;
      default = "weekly";
      description = "Cron-style schedule for btrfs scrub.";
    };
    # The mirror of extraFileSystems: a computed target a host does not want.
    # mkForce (tier 50) owns the whole list here, so a host cannot shrink it with
    # a plain assignment or a mkForce of its own (that replaces the list and loses
    # the per-device dedup this module computes). This option is the in-tree way.
    autoScrub.skipFileSystems = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "/home" ];
      description = ''
        Mount points to drop from the computed scrub list, by the exact mount point
        string as it appears in <option>fileSystems</option>. Use it for a
        filesystem whose spindle must stay quiet (a scrub reads the whole device,
        so it wakes the disk), where the automount rule above does not apply.
      '';
    };
    autoScrub.extraFileSystems = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "/data" ];
      description = ''
        Scrub targets to add to the computed list: one mount point per btrfs
        filesystem in <option>fileSystems</option>, skipping those mounted with
        <literal>x-systemd.automount</literal>. Set this for a mount the rule
        skips and whose disk you want scrubbed anyway, accepting the cost that
        the weekly timer then pulls its mount (a LUKS unlock and a spin-up on a
        laptop) and that a suspend cancels the scrub.

        Name one mount point per filesystem: a scrub reads the whole device, so a
        second entry for a filesystem that is already in the list (a subvolume
        mount of it) reads that spindle twice a week.
      '';
    };
  };

  config = mkIf cfg.enable {
    # Coverage is computed from the mount table (see header 2): nixpkgs' mkDefault
    # loses to the plain assignment in a generated hardware-configuration.nix,
    # mkForce beats it, and hosts declare nothing. One nested definition per
    # attribute path - the module system rejects `services.btrfs.autoScrub`
    # declared both as a set and as `services.btrfs.autoScrub.fileSystems`.
    services.btrfs.autoScrub = mkIf cfg.autoScrub.enable {
      enable = true;
      interval = cfg.autoScrub.interval;
      # One target per *device*, not per mount point: /, /home and /nix on
      # desktop-leto and server-nike are subvolumes of one filesystem, and a scrub
      # reads the whole disk, so three entries would read the same spindle three
      # times a week. This is nixpkgs' own rule (pinned
      # tasks/filesystems/btrfs.nix:128-146, `uniqueDeviceList`), reproduced here
      # because the mkForce below has to compute the list itself.
      fileSystems = mkForce (
        # skipFileSystems applies to the finished list, so it can drop a computed
        # target and an extraFileSystems one alike.
        lib.filter (mp: !(builtins.elem mp cfg.autoScrub.skipFileSystems)) (
          unique (
            map (e: e.mountPoint) (
              foldl' (acc: e: if any (x: x.device == e.device) acc then acc else acc ++ [ e ]) [ ] (
                mapAttrsToList
                  (mp: fs: {
                    inherit (fs) device;
                    mountPoint = mp;
                  })
                  (
                    # Round 23: comma-split the option elements before the
                    # test, the same rule as roles/data-volume.nix's
                    # optionParts - one `options` element may carry several
                    # comma-joined fstab options (services/cifs-nestor.nix
                    # spells its whole option set in one element), and the
                    # raw element equality missed those. Fleet-safe: the one
                    # automount user (laptop-p16) lists its options as
                    # separate elements, so the computed result is unchanged
                    # on all five hosts.
                    filterAttrs (
                      _: fs:
                      fs.fsType == "btrfs" && !(elem "x-systemd.automount" (flatten (map (splitString ",") fs.options)))
                    ) config.fileSystems
                  )
              )
            )
            ++ cfg.autoScrub.extraFileSystems
          )
        )
      );
    };

    # The generated btrfs-scrub-<fs> units carry no RequiresMountsFor: nixpkgs
    # builds the services from the escaped fs name only (pinned
    # tasks/filesystems/btrfs.nix:172-207; the timers are :152-170). So when a
    # target is not mounted - the rollback state: a reverted activation stops
    # data.mount, main.rs:1997-2004 - the weekly scrub service starts anyway and
    # fails on an unmounted path. Order each scrub service
    # behind its own mount point, with the name built exactly as nixpkgs builds
    # it: "btrfs-scrub-" + utils.escapeSystemdPath fs (so / -> btrfs-scrub--).
    systemd.services = mkIf cfg.autoScrub.enable (
      listToAttrs (
        map (
          fs:
          nameValuePair "btrfs-scrub-${utils.escapeSystemdPath fs}" {
            unitConfig.RequiresMountsFor = [ fs ];
          }
        ) config.services.btrfs.autoScrub.fileSystems
      )
    );
  };
}
