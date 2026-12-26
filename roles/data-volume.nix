# The mount-point guarantee for secondary volumes, fleet-wide.
#
# nixpkgs does not create a `fileSystems.<mp>` mount point (tasks/filesystems.nix
# renders the fstab entry, filesystems.nix:498, and nothing else), and the config's
# own directory-creating mechanism - systemd.tmpfiles - runs *after* the mount
# units: `systemd-tmpfiles-setup.service` is an upstream unit (nixpkgs only lists
# it; pinned nixos/modules/system/boot/systemd/tmpfiles.nix:230-236) with
# `After=local-fs.target`, `Before=sysinit.target` (measured on this host at
# /etc/systemd/system/systemd-tmpfiles-setup.service, a symlink into the systemd
# package). That flag is load-bearing for the `/dev/shm` reserved path below.
# (The pinned tmpfiles.nix:253-261 block is `systemd-tmpfiles-resetup`, the
# *switch-time* unit; it is the same ordering, not the boot one.)
#
# Rounds 24/26 pinned-refuted what this header long claimed - that a MISSING
# mount-point directory fails the mount and takes the boot down. Pinned
# systemd.mount(5) Where= says: "If the mount point does not exist at the time
# of mounting, it is created as either a directory or a file. The former is the
# usual case; the latter is done only if this mount is a bind mount and the
# source (What=) is not a directory." - the mount unit creates the leaf itself
# (the pinned manager carries the string "Failed to create mount point '%s',
# ignoring: %m"), and pinned systemd.mount(5) DirectoryMode= creates the
# mount point AND its parents (default 0755). Round 27 verified that entry
# verbatim - it is in systemd.mount(5) itself, a page round 26 had cited only
# for Where=; two round-26 "residual classes" (missing parents, mode
# determinism) were over-reads of that same page and never existed either.
# The historic missing-directory emergency-boot class does not exist on any
# boot path. What an undeclared secondary mount genuinely skips, per the
# same pins:
#   - a symlink at the mount point: mount(5) Where= forbids symlink
#     destinations, so the unit fails - the preparer removes a legacy symlink
#     and creates the real directory (repaired in the same run);
#   - a file at the mount point: creation-as-file is documented only for binds
#     with a non-directory source, so a regular mount fails on a file - the
#     preparer refuses with a named failure (the boot still stops, but at
#     the unit written for it, saying why).
# Everything else the unit owns: leaf, parents, mode (0755 - both pages'
# DirectoryMode= default). The declaration's remaining value is the two
# classes above plus the enumerated-set discipline.
# The device-absence class (a dead spindle, no keyfile, cryptsetup past
# device-timeout) is real and deliberately NOT addressed here - with no
# `nofail` it takes the boot down by the fleet's accepted design (plan §4 item
# 5), and no mkdir helps it.
#
# That is a property of the mechanism, not of one host, which is why it lives
# here. laptop-hera (hosts/laptop-hera/hardware-configuration.nix:80-85) and
# server-nike (hosts/server-nike/server-nike.nix + its hardware-configuration.nix:113)
# declare `/data` with no `nofail` - laptop-hera's options are
# `[ "compress=zstd" "noatime" ]`, server-nike's `[ "compress=zstd" "noatime" ]` on
# device `/dev/mapper/data` (both measured by eval) - so a missing disk takes each
# host's boot down by design; their directories exist today and a missing leaf
# would self-create anyway, so what their preparer owns is the classes above.
# Applied, not deferred: the hosts that mount `/data` all import this module and
# set `roles.data-volume.mountPoints`
# (`hosts/laptop-hera/laptop-hera.nix:146` - `/data` and `/sync` from round 19,
# `hosts/server-nike/server-nike.nix:196` - likewise (195 when this note was
# written, re-measured 2026-12-26; moved from 188 by the
# round-20 last-writer comment above it),
# `hosts/laptop-p16/data-volume.nix:48`, and desktop-leto's
# `hosts/desktop-leto/data-volume.nix:122`; eval claim at this revision (the
# writer's per-host sweep, one host per invocation):
# `data-mountpoint` exists on all four hosts that mount `/data`, and exists on no
# host that does not - laptop-xps is the only host with no `/data` mount and no
# preparer). laptop-p16's entry is round 18: it mounts `/data` with
# `x-systemd.automount` (hosts/laptop-p16/data-volume.nix); round 24 measured,
# from the pinned systemd.automount(5), that the generator CREATES a missing
# automount mount point and its parents itself (DirectoryMode=, default 0755);
# round 26 established the same for plain mounts via systemd.mount(5), and
# round 27 verified mount(5)'s own DirectoryMode= entry (parents and 0755
# alike). p16's preparer is the fleet's belt all the same (the classes in
# this header - the symlink and file states - plus the ordering edge), not a
# directory the generator cannot make.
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
  # unit too is the fleet's belt for an automounted volume: while the automount
  # is armed, autofs owns the path (the preparer's lookups would trigger the
  # mount), and the generator auto-creates a missing mount point itself
  # (pinned systemd.automount(5) DirectoryMode=, default 0755 - round 24
  # corrected the round-18 premise that a missing directory fails the
  # automount; it does not). What the edge still protects: the pre-arming
  # states this script names - a legacy symlink at the path, a non-directory
  # at the path - fail loudly here, before the automount unit meets them.
  # An ordering edge to a unit the host does not
  # generate is a no-op (systemd ignores ordering dependencies on units that do
  # not exist) - the round-21 root-mount case was different, because `-.mount`
  # exists live with `Before=local-fs.target`, and that edge was removed, not
  # excused (see the `after` list below). Round 23: the automount edge is
  # likewise EMITTED only when this entry's own fstab record carries the
  # option (isAutomountEntry below) - on every other entry (desktop-leto's
  # /data, laptop-hera's and server-nike's /data and /sync) no .automount
  # unit is generated at boot and the edge was dead, not honest.
  automountUnit = mp: "${utils.escapeSystemdPath mp}.automount";
  # Does THIS entry's fstab record carry x-systemd.automount? Judged by mount
  # point (not attribute key) and comma-split, like every option test here;
  # only an entry with the option generates a .automount unit at boot.
  isAutomountEntry =
    mp:
    builtins.any (
      fs: (fs.mountPoint or "") == mp && hasOption "x-systemd.automount" (fs.options or [ ])
    ) (builtins.attrValues config.fileSystems);
  # fstab options are comma-separated, and one `fileSystems.<name>.options`
  # element may carry several of them in one string (the repo's own cifs module
  # spells the whole set in one element: `services/cifs-nestor.nix`). A test
  # that looks for a whole element misses those; split first. (Round 22: the
  # old `builtins.elem "x-initrd.mount" opts` / `elem "bind"` / `elem
  # "x-systemd.automount"` tests all had this hole.)
  optionParts = opts: lib.flatten (map (lib.splitString ",") opts);
  hasOption = name: opts: builtins.elem name (optionParts opts);

  # Two classes of paths a preparer must never take over, for two different
  # reasons (round 22: the old single list conflated them, and the conflation
  # made a data volume under /mnt or /home both EXEMPT from the declaration
  # below AND refused as an entry - no legal answer - while the list's stated
  # purpose was to protect the system paths):
  #
  # systemMountPoints belong to the boot chain or the system itself - the
  # mount/closure owns their directories, and the preparer refusing an entry
  # there is the only protection (a `chmod 0755 /nix/store` on every boot would
  # be a bug with a unit name on it). The reverse-inclusion assertion below
  # exempts them and their children from the declaration, because the system -
  # not this module - creates those directories. `/dev` is here because
  # nixpkgs declares `/dev/shm` in `tasks/filesystems.nix:596`, so a `/dev/shm`
  # entry passes the "is a mount point of this config" assertion on a standard
  # config - the guard must catch it at the reserved-path test, not rely on the
  # mount test. `/tmp` and `/var/tmp` are system-owned modes (1777), not data
  # directories.
  systemMountPoints = [
    "/"
    "/boot"
    "/dev"
    "/etc"
    "/proc"
    "/run"
    "/sys"
    "/tmp"
    "/usr"
    "/var/tmp"
    "/root"
    "/nix"
  ];
  # conventionalPrefixes: the prefix itself is system-managed (the installer,
  # useradd and tmpfiles own /home, /var, ...), so the preparer refuses the
  # prefix and the reverse-inclusion assertion exempts it - but a volume
  # mounted UNDER one of them (/mnt/games, /home/share) is a data directory,
  # the shape this module exists for: its children are preparable entries, and
  # the assertion demands the declaration for them exactly as for any
  # top-level data mount. (The device-based alternative - exempt only mounts on
  # the root device - was rejected: the same partition is spelled three ways
  # (/dev/mapper/luks-..., /dev/disk/by-uuid/..., UUID=...), so string equality
  # is fragile, and a /home on its own disk has no legal answer under it.)
  conventionalPrefixes = [
    "/home"
    "/mnt"
    "/media"
    "/srv"
    "/var"
  ];

  # Canonical spelling: absolute, with no empty component (no trailing or
  # duplicate "/") and no "." or ".." component. Exactly the spellings
  # escapeSystemdPath collapses are what this rules out, and the guard has to
  # rule them out on the input, not on the escaped name:
  #   - the all-slash spellings escape to "-", so `/` in any spelling would make
  #     this module build `-mountpoint` and order it before `-.mount` - a
  #     preparer for the root filesystem itself. Attribution, measured twice
  #     (round 19 got this
  #     line wrong, round 21 corrected the citation to the definition - pinned
  #     lib/strings.nix:1723-1730 - and re-measured instead of deriving: at this
  #     revision the whole expression for "/" evaluates to `false` (splitString
  #     "/" "/" is `["" ""]`, tail `[""]`, the filter keeps it, `[""] == []` is
  #     false): the **canonical test rejects "/"** - it
  #     is not accepted-and-caught-elsewhere. `systemMountPoints` independently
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

  # The deepest OTHER prepared entry that is a proper prefix of mp - the mount
  # unit the child preparer must run after, at any nesting depth (round 22:
  # the old edge targeted the immediate parent only). Round 23: "deepest" is
  # the sort's job, not the list's order - the round-22 code took lib.last of
  # the filtered list, i.e. whichever prepared prefix the host happened to
  # list last, so mountPoints = [ "/data/x/y" "/data/x" "/data" ] picked the
  # SHALLOW "/data": the unit's after-edge and the nested-entry assertion
  # both targeted the wrong mount (measured: the deepest depends was refused
  # and the shallow one demanded). Sorted by component count, deepest first;
  # a tie is impossible - the prefix of a path at a given depth is unique, and
  # a proper prefix is strictly shorter. The empty case is handled before the
  # head call.
  nearestPreparedAncestor =
    mp:
    let
      ancestors = lib.filter (p: p != mp && lib.strings.hasPrefix (p + "/") mp) cfg.mountPoints;
      depth = p: lib.length (lib.splitString "/" p);
    in
    if ancestors == [ ] then null else lib.head (lib.sort (a: b: depth a > depth b) ancestors);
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
      explicitly. On-demand mounts (noauto / x-systemd.automount) are
      exempted by their options and need no line; this option is for the
      rest - a nofail mount whose directory is created elsewhere (a host
      unit, tmpfiles). The admissibility assertion below refuses an entry
      that is neither: an undeclared secondary mount is the declaration
      discipline this module exists to keep (round 26/27: the preparer is
      belt-and-discipline, NOT a missing-directory rescue - the module header
      records why), and an option name must not re-open it. (The criterion is
      the OPTION test below: nofail, noauto, or x-systemd.automount. The
      automount arm is grounded in the generator's auto-creation of the
      directory - pinned systemd.automount(5) DirectoryMode=; a plain
      boot-critical mount is STILL refused even though its leaf would
      self-create (systemd.mount(5) DirectoryMode=) - the declaration
      discipline is the belt, and "no preparer" for a plain mount is not
      admissible.)
    '';
  };

  config = lib.mkMerge [
    {
      # Assertions that hold whether or not any preparer is declared. The
      # reverse-inclusion one lives here on purpose: its whole job is to fire
      # when `mountPoints` is empty and the config still mounts a secondary
      # volume - the declaration discipline the module exists to keep, re-opened
      # silently by a host that adds a mount and forgets the declaration (round
      # 26: this comment used to call it the emergency-boot class; the
      # missing-directory class is pinned-refuted - see the module header).
      assertions = [
        {
          # Nothing in nixpkgs refuses two fileSystems records that generate
          # the same mount unit. The comparison is on the ESCAPED unit name,
          # not the raw string (round 22): `//data` and `/data` are different
          # strings - both legal, the mountPoint type is non-empty without a
          # trailing slash (pinned tasks/filesystems.nix:71,86) - but
          # systemd's path rule collapses them to one unit name (pinned
          # nixos/lib/utils.nix:121, the same rule mountUnit uses), and the
          # generator's listToAttrs keeps only the last - one mount config
          # silently lost, and the preparer here would prepare a directory two
          # mounts fight over. A spelling the escaper throws on (utils.nix:141)
          # maps to null: two such spellings are refused too - and a
          # mountPoint containing ".." is broken anyway, a hard error is the
          # right answer for it.
          assertion =
            let
              records = builtins.attrValues config.fileSystems;
              # tryEval's result shape is { success, value } (Nix >= 2.20;
              # this host runs 2.34.9, measured - the old { expr } shape made
              # `esc ? expr` false for every spelling, so every name collapsed
              # to null and the test fired on any host with two mounts).
              unitNames = map (
                fs:
                let
                  mp = fs.mountPoint or "";
                  esc = builtins.tryEval (utils.escapeSystemdPath mp);
                in
                if mp == "" then
                  ""
                else if esc.success then
                  esc.value
                else
                  null
              ) records;
            in
            builtins.length (lib.unique unitNames) == builtins.length records;
          message = "roles.data-volume: two config.fileSystems entries generate the same mount unit (the same path after systemd's escaping, or two spellings the escaper throws on). The generator's listToAttrs keeps only the last - one mount record silently dropped. Give each mount its own directory.";
        }
        {
          # Every mount this config makes must be accounted for: prepared
          # (mountPoints), declared unprepared, or exempted by a property the
          # test can see - a system path (the boot chain owns the directory),
          # a conventional prefix itself (the installer/useradd/tmpfiles own
          # it), stage-1 (mounted in the initrd, where this unit has not
          # run), on-demand. Round 24 corrected what on-demand MEANS, from
          # the pinned man pages (systemd.mount(5), systemd.automount(5), in
          # the pinned systemd 260.5), and round 26 extended the same
          # correction to plain mounts: noauto alone - the .mount unit is not
          # a dependency of local-fs.target, so nothing mounts at boot unless
          # another unit pulls it in. And x-systemd.automount, in ANY combo:
          # the .automount unit IS a boot dependency (pinned systemd.mount(5):
          # with x-systemd.automount "neither auto nor noauto have any
          # effect. The matching automount unit will be added as a dependency
          # to the appropriate target" - only nofail changes wanted-vs-
          # required). BUT the missing-directory class this module was
          # written to close does not exist for ANY mount: pinned
          # systemd.mount(5) Where= auto-creates a missing mount point ("If
          # the mount point does not exist at the time of mounting, it is
          # created as either a directory or a file..."), and BOTH pinned
          # pages carry DirectoryMode= - mount(5) and automount(5) alike
          # create the mount point, its parents, and default the mode to 0755
          # (round 27 verified mount(5)'s entry verbatim; round 26 had
          # over-read Where= as leaf-only). Round 23's narrowing (exempt
          # automount only with nofail) was pinned-refuted in round 24 and
          # reverted; the round-22 shape returns with the classes of record
          # from the module header: what an undeclared mount skips is the
          # legacy-symlink removal, the named file-at-path refusal, and the
          # declaration discipline itself - not a boot-critical missing
          # directory, missing parents, or mode drift. A preparer remains
          # AVAILABLE for any mount as the fleet's belt, as laptop-p16's is. The fleet grows
          # by adding mounts, not by adding declarations, so the declaration
          # cannot be the defence. (Round 22: the old test exempted
          # everything UNDER a reserved prefix - /mnt/games, /home/extra-disk,
          # /var/lib/docker-data - a secondary device of exactly the class the
          # assertion then claimed to close, through the exemption its own
          # header names. On-demand is judged by OPTION, comma-split: the old
          # message promised that exemption and the old code did not
          # implement it.)
          assertion = lib.all (
            fs:
            let
              mp = fs.mountPoint or "";
              opts = fs.options or [ ];
              stage1 = (fs.neededForBoot or false) || hasOption "x-initrd.mount" opts;
              onDemand = hasOption "noauto" opts || hasOption "x-systemd.automount" opts;
            in
            mp == ""
            || builtins.any (r: mp == r || lib.strings.hasPrefix (r + "/") mp) systemMountPoints
            || builtins.elem mp conventionalPrefixes
            || stage1
            || onDemand
            || builtins.elem mp cfg.unprepared
            || builtins.elem mp cfg.mountPoints
          ) (builtins.attrValues config.fileSystems);
          message = "roles.data-volume: a config.fileSystems mount has no preparer entry and no exemption. The mount unit creates a missing mount point itself - leaf, parents, and mode (pinned systemd.mount(5) Where= and DirectoryMode=, default 0755; automount(5) DirectoryMode= likewise) - so neither a missing directory nor missing parents nor mode drift is what this declaration guards. What an undeclared secondary mount skips: the legacy-symlink removal (mount(5) forbids symlink destinations, so the unit would fail), the named refusal of a file at the path, and the review that comes from an enumerated mount set. Exemptions: a system path or conventional prefix (the directory belongs to the system), stage-1 (mounted in the initrd), on-demand (noauto, or x-systemd.automount in any combo). Add the mount point to roles.data-volume.mountPoints, or to roles.data-volume.unprepared if the host deliberately maintains the directory another way (admissible for nofail, noauto and automount mounts).";
        }
        {
          # unprepared is the explicit exemption - it must name a mount of
          # this config (not a typo, not a path nothing mounts), and that
          # mount must be one whose missing directory cannot take the boot
          # down or fill the root-FS placeholder silently: on demand
          # (noauto), nofail, or automount - the generator auto-creates an
          # automount entry's missing directory at unit start (pinned
          # systemd.automount(5) DirectoryMode=, default 0755), so for an
          # automount mount "no preparer" is safe for the directory; the
          # residual non-directory failure modes (a file at the path) are
          # the same class the preparer itself turns into a named boot
          # failure, and nofail is what contains them wanted-vs-required
          # (pinned systemd.mount(5): with x-systemd.automount, noauto is
          # inert and only nofail softens the .automount unit's boot
          # dependency). (Round 22: the option had no admissibility test -
          # listing /data, a no-nofail boot-critical mount, was a legal
          # spelling that re-opened the emergency-boot class with an option
          # name on it. Round 23 dropped the bare automount from here on a
          # premise round 24 pinned-refuted - "the .automount unit needs the
          # directory" - and reverted it with the measured mechanism.)
          assertion = lib.all (
            mp:
            let
              records = lib.filter (fs: (fs.mountPoint or "") == mp) (builtins.attrValues config.fileSystems);
            in
            records != [ ]
            && lib.all (
              fs:
              let
                opts = fs.options or [ ];
              in
              hasOption "nofail" opts || hasOption "noauto" opts || hasOption "x-systemd.automount" opts
            ) records
          ) cfg.unprepared;
          message = "roles.data-volume.unprepared: every entry must be the mountPoint of a config.fileSystems record whose options carry nofail, noauto or x-systemd.automount - the cases where the boot cannot be lost to this mount at local-fs (noauto: the unit is not a boot dependency; nofail: it is wanted, not required) or where the generator owns the directory outright (x-systemd.automount: systemd.automount(5) DirectoryMode= auto-creates the mount point and its parents, default 0755; and pinned systemd.mount(5) Where= auto-creates the leaf for plain mounts too, so the declaration is belt-and-discipline, not a missing-directory rescue - see the module header for the classes that remain). A mount that is none of those needs a preparer (roles.data-volume.mountPoints), not an exemption.";
        }
      ];
      # Any mount whose `depends` names an automount mount point above it:
      # nixpkgs renders depends as x-systemd.requires-mounts-for= (pinned
      # tasks/filesystems.nix:239-243), which mounts that parent EAGERLY at
      # boot - silently defeating the design the automount option exists for
      # (a spindle that stays idle until first access). The warning is keyed
      # on the MOUNT CONFIG, not the preparer (round 22: the old one iterated
      # cfg.mountPoints and the immediate parent only - an unprepared entry
      # under an automount parent, or a prepared grandchild, carries the same
      # eager-mount depends and fired no warning): a prepared entry's required
      # depends triggers it, and so does an unprepared entry that carries the
      # same depends by hand. Nothing in the tree triggers this today
      # (measured); the warning is the price of the assertion, stated where
      # eval output is read.
      warnings =
        lib.optionals
          (lib.any (
            fs:
            let
              mp = fs.mountPoint or "";
              deps = fs.depends or [ ];
              automounts = map (f: f.mountPoint or "") (
                lib.filter (f: hasOption "x-systemd.automount" (f.options or [ ])) (
                  builtins.attrValues config.fileSystems
                )
              );
            in
            mp != ""
            && lib.any (
              a: a != "" && a != mp && lib.strings.hasPrefix (a + "/") mp && builtins.elem a deps
            ) automounts
          ) (builtins.attrValues config.fileSystems))
          [
            "roles.data-volume: a mount's depends names an x-systemd.automount mount point above it; nixpkgs renders depends as x-systemd.requires-mounts-for=, which mounts that parent eagerly at boot, defeating the automount design - if the parent must stay on demand, drop the depends (and do not prepare an entry under it)."
          ];
    }
    (lib.mkIf (cfg.mountPoints != [ ]) {
      assertions = [
        {
          assertion = lib.all isCanonicalMountPoint cfg.mountPoints;
          message = ''roles.data-volume.mountPoints: every entry must be a canonical absolute path - no trailing or duplicate "/", no "." or ".." component, and never "/" in any spelling (a preparer for the root filesystem would create and own a directory of the boot chain itself; the root is mounted by the system units already).'';
        }
        {
          assertion =
            lib.length (lib.unique (map utils.escapeSystemdPath cfg.mountPoints)) == lib.length cfg.mountPoints;
          message = "roles.data-volume.mountPoints: two entries produce the same unit name. With canonical paths this means the same mount point is listed twice, and systemd.services is built with listToAttrs - the last entry wins and the other preparer is silently lost.";
        }
        {
          # An entry is a directory this module creates (mode 0755) when
          # absent, and a symlink it removes in the process. System paths are
          # not directories this module may own: the boot chain and the system
          # units own them (systemMountPoints), and a conventional prefix
          # itself (/home, /var, /mnt, /media, /srv) is installer/useradd/
          # tmpfiles territory - although a data volume UNDER one of those
          # prefixes is a legal entry: that is the shape this module exists
          # for (round 22: the old single list refused it, so /mnt/games had
          # no legal answer - exempt from the declaration, refused here).
          assertion = lib.all (
            mp:
            !lib.any (r: mp == r || lib.strings.hasPrefix (r + "/") mp) systemMountPoints
            && !lib.elem mp conventionalPrefixes
          ) cfg.mountPoints;
          message = "roles.data-volume.mountPoints: a system path (a systemMountPoints entry or one under it) or a conventionalPrefixes root (/home, /var, /mnt, /media, /srv) is not a preparer entry. Those directories belong to the boot chain or the system units that create them. A data volume under a conventional prefix (/mnt/games, /home/share) IS a legal entry - that is the shape this module exists for.";
        }
        {
          # The unit exists to prepare a directory this config mounts. An entry with no
          # mount there creates a directory, chmods it (when unmounted), and mounts
          # nothing - the quiet way a typo gets a root-filesystem directory that tmpfiles
          # rules then fill. (Measured: laptop-p16 declares /data with `x-systemd.automount`
          # in hosts/laptop-p16/data-volume.nix; round 26: the generator would create
          # its missing directory itself - systemd.mount(5) Where= for plain mounts,
          # systemd.automount(5) DirectoryMode= for automounts - so the preparer is
          # the belt for the classes in the module header, not a directory the
          # generator cannot make.) Round 20: compare the **mount points**, not the
          # attribute keys - pinned tasks/filesystems.nix:84-93 makes `mountPoint` an
          # option with `default = name`, so `fileSystems."/data".mountPoint = "/data2"`
          # mounts /data2, and the old key-based test passed an entry for /data (which
          # nothing mounts, prepared) while /data2 - the real mount point - sat
          # unprepared: a silently lost declaration, exactly the class this assertion
          # exists to close.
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
          # record that claims the mount point (round 21). Round 23: the option test
          # is comma-split now - this was the one raw element equality left in the
          # file after round 22's optionParts rework, and a comma-joined element
          # ("noatime,x-initrd.mount", the cifs-nestor spelling) passed it.
          assertion = lib.all (
            mp:
            lib.all (
              fs:
              (fs.mountPoint or "") != mp
              || (!(fs.neededForBoot or false) && !hasOption "x-initrd.mount" (fs.options or [ ]))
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
          # (hosts/laptop-hera/laptop-hera.nix:100, hosts/server-nike/server-nike.nix:128
          # - the 127 written at the round-27 re-measure is now the `options` line
          # above it; re-measured 2026-12-26);
          # this assertion makes the hand-maintained fact a checked one. Round 21:
          # judge EVERY record that claims the mount point (a duplicate mountPoint
          # would hide the second record from a findFirst), and refuse a source
          # that is / or an ancestor of the entry: binding an ancestor onto the
          # entry makes the entry's dev/ino equal its parent's, which is exactly
          # the case a stat-based mount test reports as "not a mount point" -
          # the mode write would then land on the source inode. (Round 23,
          # measured: the `mountpoint` binary the repo's own guards use is
          # NOT such a blind test - util-linux 2.42.4 consults the mount
          # table, and this host's /nix/store, a same-filesystem bind of /nix
          # with equal st_dev, is reported "is a mountpoint". The refusal
          # stays - an ancestor source is still a bind the design does not
          # want - but "a stat-based mount test" means a naive st_dev
          # comparison, not the binary the fleet actually runs.) Round 22: a
          # source whose parent is under NO mount of this config lives on the
          # root filesystem - always present in stage 2, no mount unit to order
          # against, no placeholder to bind onto - and is accepted without a
          # depends (the old test demanded a parent mount it can never have: a
          # legal config with no legal answer); and a source that is the entry
          # itself or lives UNDER it is a recursive bind, refused outright
          # (the kernel ELOOPs it, and depends naming the entry's own mount
          # renders x-systemd.requires-mounts-for= on the unit's own mount).
          assertion = lib.all (
            mp:
            lib.all (
              fs:
              let
                device = fs.device or "";
                parent = builtins.dirOf device;
                # No mount of this config is the source or an ancestor of it:
                # the source is on the root filesystem.
                sourceOnRootFs =
                  !lib.any (p: p != "" && (p == device || lib.strings.hasPrefix (p + "/") device)) (
                    map (f: f.mountPoint or "") (builtins.attrValues config.fileSystems)
                  );
              in
              (fs.mountPoint or "") != mp
              || !hasOption "bind" (fs.options or [ ])
              || (
                device != ""
                && device != "/"
                && device != mp
                && !lib.strings.hasPrefix (device + "/") mp
                && !lib.strings.hasPrefix (mp + "/") device
                && (
                  sourceOnRootFs
                  || (
                    lib.any (p: (p.mountPoint or "") == parent) (builtins.attrValues config.fileSystems)
                    && lib.any (x: x == parent) (fs.depends or [ ])
                  )
                )
              )
            ) (builtins.attrValues config.fileSystems)
          ) cfg.mountPoints;
          message = "roles.data-volume.mountPoints: a bind entry must either source from the root filesystem (no mount of this config at or above the source - there is nothing to order against) or declare `depends` covering its source's parent mount (the ordering that keeps `mount -o bind` from binding a root-FS placeholder under a secondary volume). Its source must not be /, an ancestor of the entry (a stat-based mount test cannot see that bind), or the entry itself / under it (a recursive bind).";
        }
        {
          # Nested entries: if two prepared mount points nest (/data, /data/a/b -
          # with or without a mount in between), the child's preparer `mkdir -p`
          # runs in the parent's PRE-mount directory (the root FS) unless the
          # parent volume is mounted first, and nixpkgs generates that ordering
          # only from `depends` (pinned tasks/filesystems.nix:239-243; no live
          # nested mount points in this repo, measured over `fileSystems` keys:
          # / /boot /home /nix /data /sync /nestor/*). The unit adds the edge
          # below automatically, to the NEAREST prepared ancestor at any depth;
          # this assertion requires the mount config to carry the same fact
          # nixpkgs will act on. Round 22: the old edge and the old test
          # targeted the immediate parent only, so a prepared /data/a/b under a
          # prepared /data with no mount at /data/a had NO ordering edge (the
          # preparer raced data.mount and built the child directory on the root
          # FS), and the old test FORCED depends on that non-mount /data/a,
          # which renders x-systemd.requires-mounts-for= for a unit nothing
          # generates. Round 21: judge EVERY record that claims the mount point
          # (a duplicate mountPoint would hide the second record from a
          # findFirst).
          assertion = lib.all (
            mp:
            let
              ancestor = nearestPreparedAncestor mp;
            in
            ancestor == null
            || lib.all (fs: (fs.mountPoint or "") != mp || builtins.elem ancestor (fs.depends or [ ])) (
              builtins.attrValues config.fileSystems
            )
          ) cfg.mountPoints;
          message = "roles.data-volume.mountPoints: for nested entries, the child must declare `depends` covering its nearest prepared ancestor (the deepest other mountPoints entry that is a prefix of it) - the preparer orders the unit by that edge, and nixpkgs orders the mount unit by the same fact. A depends on a directory that is not a mount point of this config renders x-systemd.requires-mounts-for= for a unit nothing generates.";
        }
        {
          # The unit-name shape the canonical test allows is not a *shell-safe* shape:
          # systemd executes the Type=oneshot script as an executable - NixOS's
          # wrapper is a bash script (`writeShellScriptBin`'s `#!${runtimeShell}`
          # shebang, pinned pkgs/build-support/trivial-builders/default.nix:242-251;
          # makeJobScript picks that form because `enableStrictShellChecks` defaults
          # to false, pinned nixos/lib/systemd-lib.nix:569-574, the default at
          # nixos/modules/system/boot/systemd.nix:249) - and a "mount point"
          # like `/data;reboot` passes a path-shape test and reaches the script
          # verbatim. (Round 23: this comment and the message below said "through
          # /bin/sh" - wrong in both worlds: the wrapper's interpreter is bash.)
          # Measured with the pinned escapeSystemdPath: it escapes `;` and
          # space for the UNIT NAME (to \x3b, \x20) and says nothing about the
          # script. So the script escapes the argument, and this assertion is
          # defense-in-depth against characters no mount point needs. Round 20:
          # **space is in the allowed set** - systemd and the nixpkgs generator
          # escape it, escapeShellArg quotes it, and a legal mount point
          # (`/My Data`) must not be rejected by a belt. The wall keeps only the
          # shell-significant characters (`;`, `$`, backquotes, quotes, braces,
          # parens, pipes, newlines, …).
          assertion = lib.all (mp: builtins.match "^[ A-Za-z0-9_./+@-]+$" mp != null) cfg.mountPoints;
          message = ''roles.data-volume.mountPoints: every entry must contain only letters, digits, space and the characters "_", ".", "-", "+", "@" and "/". A ";", "$", "&", "|", "(", a quote or a backtick makes the path a shell construct: systemd executes the preparer's Type=oneshot script (a bash wrapper) as root before local-fs.target. Space is allowed (round 20) - the generator escapes it in the unit name and escapeShellArg quotes it in the script; a legal mount point must not be rejected by a belt. The script escapes its argument as well - this assertion is the belt, the escape is the braces.'';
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
            ]
            # Nested entries: a child preparer must run after the volume that
            # hosts it is mounted, or its `mkdir -p` builds the child directory
            # in the parent's pre-mount (root-FS) copy and the child mount
            # lands on the wrong filesystem. The edge is to the NEAREST
            # prepared ancestor, at any depth, emitted only when one exists
            # (round 22: the old edge targeted the immediate parent only, so a
            # prepared /data/a/b under a prepared /data with no mount at
            # /data/a had NO edge and raced data.mount). A top-level entry has
            # no prepared ancestor and gets no edge: its parent is `/`, whose
            # unit (`-.mount`) is generated live with Before=local-fs.target
            # and default dependencies (measured on this host's
            # /run/systemd/generator/-.mount) - an After= edge to it would sit
            # in a contradictory span. "Inert" was the wrong basis (round
            # 21); "no prepared ancestor, no edge" is the right one.
            ++ lib.optionals (nearestPreparedAncestor mp != null) [
              (mountUnit (nearestPreparedAncestor mp))
            ];
            before = [
              "local-fs.target"
              (mountUnit mp)
            ]
            # Round 23 (A-L1): the automount edge only when THIS entry
            # carries x-systemd.automount (isAutomountEntry above) - on
            # every other entry the .automount unit is never generated and
            # the edge was dead. The .mount edge stays unconditional: a
            # prepared entry IS a mount of this config (asserted above), so
            # its .mount unit always exists.
            ++ lib.optionals (isAutomountEntry mp) [
              (automountUnit mp)
            ]
            ++ [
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
            # Round 23 (A-L2), `_netdev` mounts: not an exemption, and the
            # preparer is still the right shape for them - this unit runs at
            # local-fs-pre (its mkdir is local), and only the mount itself
            # waits for the network. Round 26 scope note: the mount unit
            # self-creates a missing leaf here too (pinned systemd.mount(5)
            # Where=), so a `_netdev` entry's directory question is settled
            # by the unit; what the preparer adds is the same residual
            # classes as any mount (the symlink and file states, round 27's
            # corrected set - the unit owns leaf, parents, and 0755 mode),
            # so a `_netdev` entry needs a preparer (or an explicit
            # `unprepared` line) exactly like any other.
            wantedBy = [ "local-fs.target" ];
            unitConfig.DefaultDependencies = false;
            serviceConfig.Type = "oneshot";
            # escapeShellArg, not bare interpolation: see the charset assertion.
            # Scope, round 21/22: the wrapper this script runs in is an
            # executable bash script carrying `set -e` (pinned
            # nixos/lib/systemd-lib.nix:569-574 - the writeShellScriptBin form,
            # whose shebang is bash, pinned
            # pkgs/build-support/trivial-builders/default.nix:242-251; round 23
            # corrected the round-20 claim that systemd runs it "through
            # /bin/sh"), so every bare command failure is a unit failure at
            # local-fs.target. The mode
            # write is **creation-scoped**: this unit owns the mode of the
            # directory it creates, and of nothing else. An existing directory
            # - the root-FS placeholder in the unmounted state, the mounted
            # volume (or the bind SOURCE inode behind a covered path) in the
            # normal state - belongs to its own writers (tmpfiles rules, the
            # host units); re-chmodding it at every activation made this unit
            # the last writer at switch on a covered path (round 20's wound),
            # and a probe-based guard could not see a path reached through a
            # symlink. The states the script names, and what each line does in
            # each: (1) the legacy /sync symlink left by the migration that
            # moved the family share onto the volume - removed here, on the
            # boot path, where it belongs: `mkdir -p` on a dangling one fails
            # under `set -e` (emergency boot) and a mode write through a live
            # one lands on the bind source. The contract is broader than the
            # legacy artifact and stated as such: ANY symlink at a prepared
            # path is removed, because a mount point must be a real directory
            # and a mount through a symlinked path is a different device - a
            # site-local symlink at a prepared path is removed at every BODY
            # run, deliberately. Round 23 scoping (B-F-6): the body runs only
            # when the automount guard below passes, and an armed automount
            # and a symlink cannot coexist at the path anyway - the autofs
            # mount point is a real directory, and replacing it with a symlink
            # detaches the automount, which `is-active` then reports inactive,
            # so the next body run removes the symlink. There is no state in
            # which an armed automount shelters a symlink from this script. (2) a regular file or other non-directory at the
            # path: refused with a named failure - `mkdir -p` would fail under
            # `set -e` without saying why (round 22). (3) the automount entry
            # (laptop-p16): while its automount is armed, ANY lookup of the
            # path - the `-L` test, the `-d` test, `mkdir -p`'s existence
            # check - triggers the mount: the spin-up and unlock the automount
            # design exists to avoid. The script asks systemd instead
            # (`is-active` does not touch the path), and while armed does
            # nothing, because the directory is autofs's to manage from that
            # moment (this unit created it, before the first arming, with mode
            # 0755). If the manager is not reachable, `is-active` fails and
            # the script falls back to the lookups - fail-open toward creating
            # the directory, never toward skipping it. (4) a directory:
            # created or left alone as it stands.
            script = ''
              if ! ${pkgs.systemd}/bin/systemctl is-active -q ${automountUnit mp}; then
                if [ -L ${lib.strings.escapeShellArg mp} ]; then
                  ${pkgs.coreutils}/bin/rm -f ${lib.strings.escapeShellArg mp}
                fi
                if [ -e ${lib.strings.escapeShellArg mp} ] && [ ! -d ${lib.strings.escapeShellArg mp} ]; then
                  echo "${lib.strings.escapeShellArg mp} - a non-directory, non-symlink exists at the mount point; the preparer does not create over it" >&2
                  exit 1
                fi
                if [ ! -d ${lib.strings.escapeShellArg mp} ]; then
                  ${pkgs.coreutils}/bin/mkdir -p ${lib.strings.escapeShellArg mp}
                  ${pkgs.coreutils}/bin/chmod 0755 ${lib.strings.escapeShellArg mp}
                fi
              fi
            '';
          }
        ) cfg.mountPoints
      );
    })
  ];
}
