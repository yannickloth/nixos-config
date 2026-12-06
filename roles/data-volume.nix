# The mount-point guarantee for secondary volumes, fleet-wide.
#
# Nothing in nixpkgs creates a `fileSystems.<mp>` mount point: tasks/filesystems.nix
# renders the fstab entry (filesystems.nix:498) and leaves the directory to the
# initrd's fstab parser, which mounts a path it expects to exist. The
# directory-creating mechanism this config does have - systemd.tmpfiles - runs
# *after* the mount units: `systemd-tmpfiles-setup.service` is an upstream unit
# (nixpkgs only lists it; pinned
# nixos/modules/system/boot/systemd/tmpfiles.nix:230-236), and its own unit file
# - measured on this host at
# /etc/systemd/system/systemd-tmpfiles-setup.service, a symlink into the systemd
# package - says `After=local-fs.target`, `Before=sysinit.target`,
# `ExecStart=systemd-tmpfiles --create --remove --boot --exclude-prefix=/dev`.
# That flag is load-bearing for the `/dev/shm` reserved path below: without it
# tmpfiles would create entries under /dev. (The pinned tmpfiles.nix:253-261
# block is `systemd-tmpfiles-resetup`, the *switch-time* unit; it is the same
# ordering, not the boot one.) So on a host whose secondary volume's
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
# applied, not deferred: the hosts that mount `/data` all import this module and set
# `roles.data-volume.mountPoints`
# (`hosts/laptop-hera/laptop-hera.nix:139` - `/data` and `/sync` from round 19,
# `hosts/server-nike/server-nike.nix:194` - likewise (moved from 188 by the
# round-20 last-writer comment above it),
# `hosts/laptop-p16/data-volume.nix:37`, and desktop-leto's
# `hosts/desktop-leto/data-volume.nix:113`; eval claim at this revision (the
# writer's per-host sweep, one host per invocation):
# `data-mountpoint` exists on all four hosts that mount `/data`, and exists on no
# host that does not - laptop-xps is the only host with no `/data` mount and no
# preparer). laptop-p16's entry is round 18: it mounts `/data` with
# `x-systemd.automount` (hosts/laptop-p16/data-volume.nix), and an automount needs
# the directory exactly as a plain mount does.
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
  # spelling, so those paths are legal here); "/data/.." -> throw
  # (utils.nix:141, the only throw site); "/.." -> "-", **not** a throw - the fold
  # drops a leading ".." while the component list is still empty (pinned
  # utils.nix:121, utils.nix:130-132), so the result is the root spelling
  # (utils.nix:148-149). Round 19
  # caught this header claiming a measured throw for "/.." that the pinned source
  # does not produce: a measurement stated as done that was not.
  mountUnit = mp: "${utils.escapeSystemdPath mp}.mount";
  # The autofs unit `x-systemd.automount` generates. Ordering the preparer before that
  # unit too is what keeps an automounted volume honest: the autofs entry is created at
  # the mount point, so with the directory missing the automount fails, `nofail` lets
  # the boot continue, and tmpfiles then creates the mount point - and every rule under
  # it - on the root filesystem. An ordering edge to a unit a host does not generate is
  # inert (measured: `systemd-analyze verify` on the generated shape, exit 0).
  automountUnit = mp: "${utils.escapeSystemdPath mp}.automount";
  # Paths a preparer must never take over: this unit `chmod 0755`s its entry at every
  # activation, and these belong to the mount/closure that owns them.
  # `/dev` is here because nixpkgs declares `/dev/shm` in
  # `tasks/filesystems.nix:596`, so a `/dev/shm` entry passes the
  # "is a mount point of this config" assertion on a standard config - the
  # guard must catch it at the reserved-path test, not rely on the mount test.
  reservedMountPoints = [
    "/"
    "/boot"
    "/dev"
    "/etc"
    "/root"
    "/mnt"
    "/media"
    "/srv"
    "/home"
    "/nix"
    "/proc"
    "/run"
    "/sys"
    "/tmp"
    "/usr"
    "/var"
  ];

  # Canonical spelling: absolute, with no empty component (no trailing or
  # duplicate "/") and no "." or ".." component. Exactly the spellings
  # escapeSystemdPath collapses are what this rules out, and the guard has to
  # rule them out on the input, not on the escaped name:
  #   - the all-slash spellings escape to "-", so `/` in any spelling would make
  #     this module build `-mountpoint` and order it before `-.mount`, chmod 0755
  #     on the root filesystem. Attribution, measured twice (round 19 got this
  #     line wrong, round 21 corrected the citation to the definition - pinned
  #     lib/strings.nix:1723-1730 - and re-measured instead of deriving: at this
  #     revision the whole expression for "/" evaluates to `false` (splitString
  #     "/" "/" is `["" ""]`, tail `[""]`, the filter keeps it, `[""] == []` is
  #     false): the **canonical test rejects "/"** - it
  #     is not accepted-and-caught-elsewhere. `reservedMountPoints` independently
  #     blocks "/" and every child of a system path. Name the guard that blocks
  #     each spelling: a defence credited to the wrong assertion vanishes the
  #     moment someone edits the right one.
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

  options.roles.data-volume.unprepared = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    example = [ "/nestor/DA" ];
    description = ''
      Mount points that deliberately have no mount-point preparer, declared
      explicitly: on-demand mounts (cifs that nothing mounts at boot) whose
      directory is created when the mount is made. The reverse-inclusion
      assertion below refuses to guess; every exemption is a line here.
    '';
  };

  config = lib.mkMerge [
    {
      # Assertions that hold whether or not any preparer is declared. The
      # reverse-inclusion one lives here on purpose: its whole job is to fire
      # when `mountPoints` is empty and the config still mounts a secondary
      # volume - the emergency-boot class the module exists to prevent, re-opened
      # silently by a host that adds a mount and forgets the declaration.
      assertions = [
        {
          # Nothing in nixpkgs refuses two fileSystems records with the same
          # mountPoint: the mount units they generate carry the same name
          # (same path, same escaping), and the generator's listToAttrs keeps
          # only the last - one mount config silently lost, and the preparer
          # here would prepare a directory two mounts fight over. Make the
          # collision a hard error.
          assertion =
            builtins.length (
              lib.unique (map (fs: fs.mountPoint or "") (builtins.attrValues config.fileSystems))
            ) == builtins.length (builtins.attrValues config.fileSystems);
          message = "roles.data-volume: two config.fileSystems entries declare the same mountPoint; the mount units nixpkgs generates for them carry the same name, so one of the two records is silently dropped by the generator's listToAttrs. Give each mount its own directory.";
        }
        {
          # Every mount this config makes (that is not a system path, not
          # stage-1, not on-demand, and not declared `unprepared`) must have a
          # preparer. The fleet grows by adding mounts, not by adding
          # declarations, so the declaration cannot be the defence.
          assertion = lib.all (
            fs:
            let
              mp = fs.mountPoint or "";
              opts = fs.options or [ ];
              stage1 = (fs.neededForBoot or false) || builtins.elem "x-initrd.mount" opts;
            in
            mp == ""
            || builtins.any (r: mp == r || lib.strings.hasPrefix (r + "/") mp) reservedMountPoints
            || stage1
            || builtins.elem mp cfg.unprepared
            || builtins.elem mp cfg.mountPoints
          ) (builtins.attrValues config.fileSystems);
          message = "roles.data-volume: a config.fileSystems mount has no preparer entry. A missing directory takes local-fs.target down at boot unless the mount carries nofail/noauto/x-systemd.automount - and with nofail the tmpfiles rules fill the root-FS placeholder instead. Add the mount point to roles.data-volume.mountPoints, or to roles.data-volume.unprepared if the directory is created elsewhere.";
        }
      ];
      # A prepared entry whose parent is an automount: the required `depends`
      # makes nixpkgs render x-systemd.requires-mounts-for=, which mounts the
      # parent EAGERLY at boot - silently defeating the design the automount
      # option exists for (a spindle that stays idle until first access).
      # Nothing in the tree triggers this today (measured); the warning is the
      # price of the assertion, stated where eval output is read.
      warnings =
        lib.optionals
          (lib.any (
            mp:
            let
              parent = builtins.dirOf mp;
            in
            parent != "/"
            && builtins.any (
              fs: (fs.mountPoint or "") == parent && builtins.elem "x-systemd.automount" (fs.options or [ ])
            ) (builtins.attrValues config.fileSystems)
          ) cfg.mountPoints)
          [
            "roles.data-volume: a prepared mount point sits under an x-systemd.automount parent; the depends the bind/nested assertions require makes nixpkgs mount that parent eagerly at boot, defeating the automount design - if the parent must stay on demand, do not prepare an entry under it."
          ];
    }
    (lib.mkIf (cfg.mountPoints != [ ]) {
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
          # A preparer `mkdir -p`s its entry and `chmod 0755`s it at every activation, so
          # an entry is a directory this module takes over. System-critical paths are not
          # that: their mode belongs to the mount/closure that owns them, and a
          # `chmod 0755 /nix/store` on every boot is a bug with a unit name on it.
          assertion = lib.all (
            mp: !lib.any (r: mp == r || lib.strings.hasPrefix (r + "/") mp) reservedMountPoints
          ) cfg.mountPoints;
          message = "roles.data-volume.mountPoints: a system-critical path (or one under it) is not a preparer entry. This module creates and chmods 0755 every entry at every activation; declare those mounts through `fileSystems` and stage 1, not through a preparer.";
        }
        {
          # The unit exists to prepare a directory this config mounts. An entry with no
          # mount there creates a directory, chmods it (when unmounted), and mounts
          # nothing - the quiet way a typo gets a root-filesystem directory that tmpfiles
          # rules then fill. (Measured: laptop-p16 declares /data with `x-systemd.automount`
          # in hosts/laptop-p16/data-volume.nix, so its mount point needs this preparer as
          # much as a plain mount does.) Round 20: compare the **mount points**, not the
          # attribute keys - pinned tasks/filesystems.nix:84-93 makes `mountPoint` an
          # option with `default = name`, so `fileSystems."/data".mountPoint = "/data2"`
          # mounts /data2, and the old key-based test passed an entry for /data (which
          # nothing mounts, prepared) while /data2 - the real mount point - sat
          # unprepared: the emergency-boot class, re-opened silently by the test itself.
          # The same fact made the old test a false positive on the legal spelling
          # `fileSystems.data = { mountPoint = "/data"; … }`.
          assertion = lib.all (
            mp: builtins.elem mp (map (fs: fs.mountPoint) (builtins.attrValues config.fileSystems))
          ) cfg.mountPoints;
          message = "roles.data-volume.mountPoints: every entry must be the `mountPoint` of a mount of this config (`config.fileSystems` values, not attribute keys), so the directory this unit prepares is the one something mounts.";
        }
        {
          # The preparer is a stage-2 unit (`wantedBy = [ local-fs.target ]`). A mount
          # flagged for boot - `neededForBoot = true`, or the `x-initrd.mount` option
          # nixpkgs appends via `utils.fsNeededForBoot` (pinned tasks/filesystems.nix
          # :231-238, utils.nix:57-68) - is mounted in the initrd, by the initrd's own
          # fstab generator, where this unit has not run and the `local-fs.target` it
          # orders against is the initrd's, a different target. Every assertion above
          # passes on such an entry. Grep-verified at this commit: no `neededForBoot`,
          # no `x-initrd.mount`, no tmpfs `/data` in the repo - so this is the
          # reachable shape of a latent attack, asserted rather than promised. Looked
          # up by mount point, same reason as the assertion above, judging EVERY
          # record that claims the mount point (round 21).
          assertion = lib.all (
            mp:
            lib.all (
              fs:
              (fs.mountPoint or "") != mp
              || (!(fs.neededForBoot or false) && !lib.any (o: o == "x-initrd.mount") (fs.options or [ ]))
            ) (builtins.attrValues config.fileSystems)
          ) cfg.mountPoints;
          message = "roles.data-volume.mountPoints: no entry may be a boot-critical mount (`neededForBoot` / `x-initrd.mount`): a stage-1 mount is mounted in the initrd, where the mount-point preparer cannot have run.";
        }
        {
          # A bind mount (`options = [ "bind" ]`, device = a path) mounts a **source
          # directory**, and nixpkgs orders it after the mount that hosts that source
          # only through `depends` (pinned tasks/filesystems.nix:239-243, the
          # `x-systemd.requires-mounts-for=` append; `filesystems.nix:31,49` does the
          # `fsBefore` toposort). Without that edge, a bind whose source lives on a
          # secondary volume can mount against the root-FS placeholder - `mount -o
          # bind` succeeds against an empty directory, silently, every boot. The
          # fleet's own binds carry `depends = [ "/data" ]` by hand
          # (hosts/laptop-hera/laptop-hera.nix:97, hosts/server-nike/server-nike.nix:126);
          # this assertion makes the hand-maintained fact a checked one. Round 21:
          # judge EVERY record that claims the mount point (a duplicate mountPoint
          # would hide the second record from a findFirst), and refuse a source
          # that is / or an ancestor of the entry: binding an ancestor onto the
          # entry makes the entry's dev/ino equal its parent's, which is exactly
          # the case a stat-based mount test reports as "not a mount point" -
          # the mode write would then land on the source inode.
          assertion = lib.all (
            mp:
            lib.all (
              fs:
              let
                device = fs.device or "";
                parent = builtins.dirOf device;
              in
              (fs.mountPoint or "") != mp
              || !(lib.any (o: o == "bind") (fs.options or [ ]))
              || (
                device != ""
                && device != "/"
                && !lib.strings.hasPrefix (device + "/") mp
                && lib.any (p: (p.mountPoint or "") == parent) (builtins.attrValues config.fileSystems)
                && lib.any (x: x == parent) (fs.depends or [ ])
              )
            ) (builtins.attrValues config.fileSystems)
          ) cfg.mountPoints;
          message = "roles.data-volume.mountPoints: a bind entry must declare `depends` covering its source's parent mount (the ordering that keeps `mount -o bind` from binding a root-FS placeholder under a secondary volume), and its source must not be / or an ancestor of the entry (a stat-based mount test cannot see that bind).";
        }
        {
          # Nested entries: if two prepared mount points nest (`/data`, `/data/sub`),
          # the child's preparer `mkdir -p` runs in the parent's PRE-mount directory
          # (the root FS) unless the parent is ordered first, and nixpkgs generates
          # that ordering only from `depends` (pinned tasks/filesystems.nix:239-243;
          # no live nested mount points in this repo, measured over `fileSystems`
          # keys: / /boot /home /nix /data /sync /nestor/*). The unit adds the edge
          # below automatically; this assertion requires the mount config to carry
          # the same fact nixpkgs will act on. Round 21: judge EVERY record that
          # claims the mount point (a duplicate mountPoint would hide the second
          # record from a findFirst).
          assertion = lib.all (
            mp:
            let
              parent = builtins.dirOf mp;
            in
            !lib.any (p: p != mp && lib.strings.hasPrefix (p + "/") mp) cfg.mountPoints
            || lib.all (fs: (fs.mountPoint or "") != mp || lib.any (x: x == parent) (fs.depends or [ ])) (
              builtins.attrValues config.fileSystems
            )
          ) cfg.mountPoints;
          message = "roles.data-volume.mountPoints: for nested entries, the child must declare `depends` covering its parent prepared mount - the preparer orders the unit by that edge, and nixpkgs orders the mount unit by the same fact.";
        }
        {
          # The unit-name shape the canonical test allows is not a *shell-safe* shape:
          # systemd runs a Type=oneshot script through /bin/sh, and a "mount point"
          # like `/data;reboot` passes a path-shape test and reaches the script
          # verbatim. Measured with the pinned escapeSystemdPath: it escapes `;` and
          # space for the UNIT NAME (to \x3b, \x20) and says nothing about the
          # script. So the script escapes the argument, and this assertion is
          # defense-in-depth against characters no mount point needs. Round 20:
          # **space is in the allowed set** - systemd and the nixpkgs generator
          # escape it, escapeShellArg quotes it, and a legal mount point
          # (`/My Data`) must not be rejected by a belt. The wall keeps only the
          # shell-significant characters (`;`, `$`, backquotes, quotes, braces,
          # parens, pipes, newlines, …).
          assertion = lib.all (mp: builtins.match "^[ A-Za-z0-9_./+@-]+$" mp != null) cfg.mountPoints;
          message = ''roles.data-volume.mountPoints: every entry must contain only letters, digits, space and the characters "_", ".", "-", "+", "@" and "/". A ";", "$", "&", "|", "(", a quote or a backtick makes the path a shell construct: systemd runs the preparer's Type=oneshot script through /bin/sh as root before local-fs.target. Space is allowed (round 20) - the generator escapes it in the unit name and escapeShellArg quotes it in the script; a legal mount point must not be rejected by a belt. The script escapes its argument as well - this assertion is the belt, the escape is the braces.'';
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
              # Nested entries: a child preparer must run after the parent volume is
              # mounted, or its `mkdir -p` builds the child directory in the parent's
              # pre-mount (root-FS) copy and the child mount lands on the wrong
              # filesystem. Round 21: the edge is emitted ONLY when the parent is a
              # mount point of this config. For a top-level entry the parent is `/`,
              # and the root unit (`-.mount`) is a generated unit with
              # Before=local-fs.target and default dependencies (measured on this
              # host's /run/systemd/generator/-.mount) - an After= edge to it is safe
              # only while the root has no job (the x-initrd.mount case, where it is
              # mounted in the initrd), and on a non-initrd root it would sit in a
              # contradictory span with Before=local-fs.target. "Inert" was the
              # wrong basis; "the parent is a unit this config generates and that
              # has a job" is the right one.
            ]
            ++ lib.optionals (
              builtins.dirOf mp != "/"
              && builtins.any (fs: (fs.mountPoint or "") == (builtins.dirOf mp)) (
                builtins.attrValues config.fileSystems
              )
            ) [ (mountUnit (builtins.dirOf mp)) ];
            before = [
              "local-fs.target"
              (mountUnit mp)
              (automountUnit mp)
              # Statement of intent against the mode's other writers: the preparer
              # precedes both tmpfiles passes (boot `systemd-tmpfiles-setup` and the
              # switch-time `systemd-tmpfiles-resetup`, pinned
              # nixos/modules/system/boot/systemd/tmpfiles.nix:253-261). Round 20
              # measured why the ordering alone is NOT enough at switch: activation
              # runs the changed units' starts via `sysinit-reactivation.target`
              # **before** the restart/start batches (pinned
              # switch-to-configuration-ng/src/main.rs:2233-2239 activate,
              # switch-to-configuration-ng/src/main.rs:2439-2452 the re-activation
              # that re-runs tmpfiles, switch-to-configuration-ng/src/main.rs:2513-2568
              # the restarts), so tmpfiles is last at boot - the script's
              # creation-scoped mode write (below) is what keeps this unit from
              # being last at switch.
              "systemd-tmpfiles-setup.service"
              "systemd-tmpfiles-resetup.service"
            ];
            wantedBy = [ "local-fs.target" ];
            unitConfig.DefaultDependencies = false;
            serviceConfig.Type = "oneshot";
            # escapeShellArg, not bare interpolation: see the charset assertion.
            # Scope, round 21 (superseding the round-20 text): the wrapper this
            # script runs in carries `set -e` (pinned nixos/lib/systemd-lib.nix:571),
            # so every bare command failure is a unit failure at
            # local-fs.target. The mode write is therefore **creation-scoped**: this
            # unit owns the mode of the directory it creates, and of nothing else.
            # An existing directory - the root-FS placeholder in the unmounted
            # state, the mounted volume (or the bind SOURCE inode behind a covered
            # path) in the normal state - belongs to its own writers (tmpfiles
            # rules, the host units); re-chmodding it at every activation made this
            # unit the last writer at switch on a covered path (round 20's wound),
            # and a probe-based guard could not see a path reached through a
            # symlink. Two further states the round-21 audit forced: (1) the legacy
            # /sync symlink left by the migration that moved the family share onto
            # the volume - the activation scripts remove it, but `boot` never
            # activates, so a `boot`+reboot into the new units met the symlink:
            # `mkdir -p` on a dangling one fails under `set -e` (emergency boot)
            # and a mode write through a live one lands on the bind source; the
            # symlink is removed here, on the boot path, where it belongs. (2) the
            # automount state (laptop-p16): at the preparer's own run the directory
            # is bare and created as 0755; once the automount is armed the
            # directory exists on every later run, so nothing here re-writes its
            # mode - the unit guarantees the directory exists, with mode 0755 when
            # it created it, and stays out of the way afterwards.
            script = ''
              if [ -L ${lib.strings.escapeShellArg mp} ]; then
                ${pkgs.coreutils}/bin/rm -f ${lib.strings.escapeShellArg mp}
              fi
              if [ ! -d ${lib.strings.escapeShellArg mp} ]; then
                ${pkgs.coreutils}/bin/mkdir -p ${lib.strings.escapeShellArg mp}
                ${pkgs.coreutils}/bin/chmod 0755 ${lib.strings.escapeShellArg mp}
              fi
            '';
          }
        ) cfg.mountPoints
      );
    })
  ];
}
