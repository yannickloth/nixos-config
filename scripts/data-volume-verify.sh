#!/bin/sh
# Stage 3 of the /data rollout on desktop-leto: post-reboot gate checks. Full plan:
# ops/plans/2026-12-04-desktop-leto-data-volume.md
#
# Read-only. Run as nicky: sh scripts/data-volume-verify.sh
# The btrfs subvolume checks, the disk-health checks and the volume-space check need
# root and call sudo themselves - so `sudo -v` first, otherwise they report SKIP (as
# nicky the subvolume ioctl is EPERM, and a check that cannot run must not report
# FAIL on a healthy volume, nor PASS on a broken one). The Studio and user-postgres
# checks read $HOME and the invoking user's systemd user manager, so running
# this under sudo would test root's (nonexistent) user manager and print a
# misleading PASS "for nicky".
#
# Each check prints PASS/FAIL. The tmpfiles `v` type falls back to a plain
# directory silently, so the subvolume checks are gates, not wishes.
res=0
skips=0
todos=0
chk() { # name, command
  if eval "${2}" >/dev/null 2>&1; then echo "PASS  $1"; else echo "FAIL  $1"; res=1; fi
}
show() { echo "--- $1"; eval "${2}" 2>&1 | sed 's/^/    /'; }

# Root-gated helpers. `sudo -n true` succeeds only when a sudo ticket is cached.
# A check that cannot execute must not push the gate to FAIL (the operator would
# chase a phantom) and must not PASS, so it becomes a counted SKIP and the gate
# stays closed. Note the shell semantics these two functions exist to avoid: in
# `if ! f; then`, the `then` branch runs when f exits NON-zero - writing the
# guard as a negated predicate is exactly how a gate ends up running its checks
# in the state where it cannot, and skipping them where it can.
has_sudo() { sudo -n true 2>/dev/null; }
root_chk() { # name, command (the command is run with sudo)
  if has_sudo; then
    chk "$1" "sudo ${2}"
  else
    echo "SKIP  $1 (root: run sudo -v, then re-run)"
    skips=$((skips + 1))
  fi
}
root_show() { # name, command (a printout, never a check: it must not touch res)
  if has_sudo; then
    show "$1" "sudo ${2}"
  else
    echo "SKIP  $1 (root: run sudo -v to see it; this line is a printout, not a gate)"
  fi
}

[ "$(hostname)" = "desktop-leto" ] || echo "WARNING: not on desktop-leto"

show "/data mount"           "findmnt /data"
chk  "/data is btrfs"        "findmnt -n -o FSTYPE /data | grep -qx btrfs"
chk  "/data mounted at the fs-tree root" "findmnt -n -o OPTIONS /data | grep -q 'subvolid=5'"
chk  "/data is a real mount, not a directory" "findmnt -n -o SOURCE /data | grep -q luks-af4c506e"
# btrfs-progs 6.19 prints `ID <n> gen <n> top level <n> path <name>` in lower
# case, with no header line (verified against the binary's format string), so the
# pattern is `path <name>`, anchored to the end of the line so `/data2`-style
# names cannot match.
root_chk "steam is a subvolume" "btrfs subvolume list /data | grep -qE 'path steam\$'"
root_chk "lutris is a subvolume" "btrfs subvolume list /data | grep -qE 'path lutris\$'"
root_show "subvolume list"   "btrfs subvolume list /data"
show "directory ownership"  "ls -ld /data /data/shared /data/steam /data/steam/* /data/lutris /data/lutris/*"
# Both negations are vacuous on an absent system: `! findmnt /data/postgres`
# passes with no /data at all, and a missing 00-nixos.conf has no postgres rule.
# So each is anchored on the positive state it is supposed to describe.
chk  "no service data under the mount" "findmnt /data >/dev/null && ! findmnt /data/postgres >/dev/null 2>&1"
chk  "no postgres rule in tmpfiles" "test -f /etc/tmpfiles.d/00-nixos.conf && ! grep -q '/data/postgres' /etc/tmpfiles.d/00-nixos.conf"
chk  "fstab entry exists, is required and not user-mountable" "grep -q '/data ' /etc/fstab && ! grep '/data ' /etc/fstab | grep -q 'noauto\\|nofail\\|user'"
# is-active on data.mount is also satisfied by an adopted mount: a mount made by
# hand is adopted by systemd (measured on this host: data.mount is active with
# zero journal records this boot, because the mount existed before the unit).
# What must be true is that the *unit* exists and points at this volume, so the
# What= property is checked too (systemd's own record, not findmnt's).
chk  "data.mount active, unit-managed for this volume" "systemctl is-active -q data.mount && systemctl show -p What --value data.mount | grep -q luks-af4c506e"
# Type=oneshot without RemainAfterExit is *inactive* after it has run, so
# is-active is not the evidence here; ExecMainStatus is. `systemctl show -q`
# does not suppress it - systemctl(1): "This does not suppress output of
# commands for which the printed output is the only result (like show)" - so use
# the value form, which prints just `0`. A unit systemd has never seen is
# materialised on D-Bus with LoadState=not-found and ExecMainStatus=0, so the
# status alone would PASS on a missing unit: ExecMainPID must be non-zero too
# (the real run on this host: ExecMainPID 278198).
# ExecMainStatus is sticky across boots - it reports the last run of the unit, not
# the state of the directory. Round 21 split this check: the mode conjunct is no
# longer the unit's to prove. The preparer's mode write is creation-scoped (it
# chmods 0755 only the directory it creates), so on a mounted volume the root's
# mode is the volume's own, and an admin who chmods it keeps it - asserting 755
# here would fail a legitimate state. What the unit still owns: the placeholder
# directory is 0755 in the unmounted state.
chk  "data-mountpoint ran" "[ \"$(systemctl show -p ExecMainStatus --value data-mountpoint.service)\" = 0 ] && [ \"$(systemctl show -p ExecMainPID --value data-mountpoint.service)\" != 0 ]"
chk  "/data placeholder is a real 0755 dir when unmounted (skipped while mounted)" "mountpoint -q /data 2>/dev/null || { [ ! -L /data ] && [ -d /data ] && [ \"$(stat -c %a /data)\" = 755 ]; }"
chk  "beesd@hdd running"     "systemctl is-active -q beesd@hdd.service"
chk  "beesd@btrfs running"   "systemctl is-active -q beesd@btrfs.service"
# The timer alone proves nothing: assert the command it fires at, target included
# (the trailing space class is why: nixpkgs builds `scrub start -B  <fs>` with two
# spaces, and `*/data` would also match `/data2`).
chk  "weekly scrub covers /data" "systemctl is-enabled -q btrfs-scrub-data.timer && systemctl cat btrfs-scrub-data.service | grep -qE 'scrub start -B[[:space:]]+/data[[:space:]]*\$'"
chk  "weekly scrub ordered behind /data" "systemctl show -p RequiresMountsFor --value btrfs-scrub-data.service | grep -qw /data"
# A scrub that is scheduled is not a scrub that has run. `btrfs scrub status` exits
# non-zero when /data is not mounted; its state line is printed, and a volume whose
# first weekly scrub has not finished says `cancelled` (the spelling is in the
# btrfs-progs 6.19 binary's string table, beside `%s done`), so the note is a TODO.
root_chk "scrub status readable on /data" "btrfs scrub status /data"
if has_sudo; then
  show "scrub status"        "sudo btrfs scrub status /data"
  if sudo btrfs scrub status /data 2>/dev/null | grep -qi cancel; then
    echo "TODO  no completed scrub on /data yet - check again after the first weekly timer run"
    todos=$((todos + 1))
  fi
fi
# list-unit-files exits 0 with an empty table, so the check is on its output.
# list-unit-files prints an empty table and exits 0, so an unreadable systemd
# (no /run/systemd/system) would PASS. Anchor on the positive state.
chk  "postgresql gone"       "test -d /run/systemd/system && ! systemctl list-unit-files --no-legend 'postgresql*' | grep -q '^postgresql'"
show "preserved cluster trees" "ls -la /var/lib/postgres-pre-data/ 2>/dev/null"
echo "    Restore order (measured, and it is not cosmetic): with this config applied"
echo "    /data IS the spindle, and the switch of a REVERTED config both unmounts /data"
echo "    (switch-to-configuration-ng main.rs:1997-2004 drops mounts the new config has"
echo "    no entry for) and starts postgresql.service, whose preStart runs initdb into"
echo "    the tmpfiles-created empty /data/postgres/18 (pinned postgresql.nix:768-778)."
echo "    So the cluster goes back BEFORE the revert is activated:"
echo "    Precondition: revert the WORKING TREE first (git checkout of the"
echo "    pre-change commits), so the tree you switch IS the reverted config."
echo "    After that activation /data STAYS UNMOUNTED - activating a config"
echo "    without the entry stops data.mount, and mounts are never remade by the"
echo "    next switch (main.rs:1296-1322: compare_units returns Equal and the"
echo "    match does nothing). Do NOT remount /data: the reverted generation has"
echo "    no fstab entry for it, and a manual mount would put the spindle over"
echo "    the restored cluster. Coming forward again is the boot+reboot path,"
echo "    not a switch onto an unmounted mount point (scripts/data-volume-prepare.sh"
echo "      sudo systemctl stop postgresql.service 2>/dev/null || true"
echo "      sudo systemctl stop beesd@hdd.service   # active+enabled: it keeps /data busy"
echo "      # close any Steam/Lutris session with a cwd under /data first, then:"
echo "      sudo umount /data"
echo "      sudo mkdir -p /data/postgres"
echo "      sudo mv /var/lib/postgres-pre-data/original-<date>/. /data/postgres"
echo "      sudo chown postgres:postgres /data/postgres; sudo chmod 0750 /data/postgres"
echo "      sudo nixos-rebuild switch --flake .#desktop-leto   # reverted: postgres back"
echo "    umount answers 'target is busy' while beesd@hdd runs (its ExecStart works on"
echo "    /data). A later switch that changes the /data mount options is a mount-unit"
echo "    RELOAD (main.rs:1993-1995: option change goes to units_to_reload, i.e."
echo "    systemctl reload = mount -o remount), which needs NO unbusy mount and"
echo "    succeeds with bees/Steam running - the busy mount does not block it. It"
echo "    fails only when btrfs refuses the option change - a failed job, exit 4."
echo "    The bees stop above is for the umount path, not for that one."
echo "    Never activate an older generation before this - by boot entry, by"
echo "    --rollback, any way: it unmounts /data, creates /data/postgres{,/18} from"
echo "    its own tmpfiles rules and runs initdb into them."
show "bees index sizing"     "systemctl show -p MemoryMin -p LimitMEMLOCK beesd@hdd.service beesd@btrfs.service"
# These are checks, not printouts: a `show` never touches $res, so a hard-failing
# smartctl or usage report left "GATE: all checks passed" standing.
# The disk is derived from the volume's own mapper, not spelled /dev/sda: the
# health of the wrong disk must not be able to PASS this gate. The derivation runs
# as root because it cannot be done otherwise - `lsblk -no PKNAME` on the mapper is
# EMPTY for an unprivileged user (measured on this host), which would skip this
# block even with a sudo ticket.
disk=""
if has_sudo; then disk=$(sudo lsblk -no PKNAME "$(findmnt -n -o SOURCE /data)" 2>/dev/null | head -1); fi
if has_sudo && [ -n "$disk" ]; then
  show "disk health ($disk)" "sudo smartctl -H /dev/${disk}; sudo smartctl -A /dev/${disk} | grep -E 'Reallocated_Sector_Ct|Current_Pending_Sector|Spin_Retry_Count'"
  # smartctl's own exit status is the health verdict (2 = SMART failing), which is
  # version-robust; the ATA/SCSI wording is not ("verified to be OK" is SCSI only).
  chk  "disk SMART self-assessment passes" "sudo smartctl -H /dev/${disk}"
  # Threshold chosen so the gate stays meaningful on a 17-year-old spindle: a
  # non-zero Current_Pending_Sector means sectors the drive cannot read right now
  # (the early warning this gate is for), so it must be 0. Reallocated sectors and
  # Spin_Retry_Count are printed for the operator, not gated - a used disk can
  # carry some and keep a perfectly healthy track record, and a permanently red
  # gate is a gate the operator learns to ignore.
  # The value is read OUTSIDE the checked string: `$( … )` inside a double-quoted
  # argument restarts the quoting rules, so an awk program written there as
  # '{ print \$NF }' reaches awk with a literal backslash (measured: "awk: backslash
  # not last character on line"), which fails the gate on a healthy disk.
  pending=$(sudo smartctl -A "/dev/${disk}" | awk '/Current_Pending_Sector/ { print $NF }' | head -1)
  chk  "disk has no pending sectors (raw value: $pending)" "test \"$pending\" = 0"
  show "volume space"      "sudo btrfs filesystem usage -T /data"
  chk  "volume space readable" "sudo btrfs filesystem usage -T /data | grep -qi 'Device size'"
else
  if has_sudo; then
    echo "SKIP  disk health + volume space (the /data mount answered no holder device - check findmnt/lsblk)"
  else
    echo "SKIP  disk health + volume space (root: run sudo -v, then re-run)"
  fi
  skips=$((skips + 2))
fi

# Unsloth Studio is disabled on this host. Its units live under `mkIf cfg.enable`
# in the home-manager module, so the switch stops generating them, and the
# EnvironmentFile override is gated as a whole attribute, so no empty unit file is
# written either. The unit file the Studio-enabled generation left behind is not
# wanted by any target, so it cannot start, but it should still be removed.
# The user manager is unreachable from a non-graphical session: `systemctl --user`
# then answers with an error, and 2>/dev/null turns it into an empty table - a PASS
# with nothing measured. Anchor on the session's own D-Bus socket, and skip when it
# is absent (a check that cannot run is a SKIP, not a FAIL of the config).
bus="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bus"
if [ -S "$bus" ]; then
  unit="$HOME/.config/systemd/user/unsloth-studio.service"
  if systemctl --user is-enabled -q unsloth-studio.service 2>/dev/null; then
    echo "TODO  unsloth-studio.service is still enabled: systemctl --user disable --now unsloth-studio.service; rm $unit"
    todos=$((todos + 1))
  elif [ -e "$unit" ]; then
    echo "TODO  stale $unit from the Studio-enabled generation: rm $unit; systemctl --user daemon-reload"
    todos=$((todos + 1))
  else
    echo "PASS  no Studio user unit for $(id -un)"
  fi
  # Positive anchor inside the anchor: a real user session lists units, so the
  # negation below is measured against a populated table.
  chk  "no user postgres unit for nicky" "systemctl --user list-unit-files --no-legend | grep -q . && ! systemctl --user list-unit-files --no-legend 'postgresql*' | grep -q '^postgresql'"
else
  echo "SKIP  Studio + user postgres units: no user manager socket at $bus (run this in the desktop session)"
  skips=$((skips + 2))
fi

# The games only live here once each account has registered its library. Steam
# owns ~/.config/Steam/libraryfolders.vdf, so this is checked, not configured.
for u in nicky aeiuno sven aaron; do
  d="/home/$u/.config/Steam/libraryfolders.vdf"
  # The account's home is 0700, so as another user every test on $d - readable,
  # writable, even -e - is EACCES, not "the file is absent". Test the home first,
  # otherwise the SKIP branch below is unreachable and all four accounts print
  # "has not started Steam yet".
  if [ ! -r "/home/$u" ]; then
    echo "TODO  $u: run this check as $u - Steam -> Settings -> Storage -> Add Drive -> /data/steam/$u (/home/$u is 0700, $(id -un) cannot read it)"
    todos=$((todos + 1))
  elif [ -r "$d" ]; then
    if grep -q "/data/steam/$u" "$d"; then echo "PASS  steam library registered for $u";
    else echo "TODO  $u: Steam -> Settings -> Storage -> Add Drive -> /data/steam/$u"; todos=$((todos + 1)); fi
  elif [ -e "$d" ]; then
    # The account's home is 0700, so a non-root run gets EACCES, which is not
    # "Steam never started". Say which one it is, and how to check it.
    echo "TODO  $u: libraryfolders.vdf exists but is not readable by $(id -un) - run this check as $u (Steam -> Settings -> Storage -> Add Drive -> /data/steam/$u)"
    todos=$((todos + 1))
  else
    echo "TODO  $u has not started Steam yet (no libraryfolders.vdf)"
    todos=$((todos + 1))
  fi
done

echo
# A gate that could not execute is not a pass: the subvolume gates are the whole
# point of this script (tmpfiles `v` falls back to a plain directory silently), so
# skipped root checks keep the gate closed until they run. Manual TODOs do not
# close the gate - they are the per-account clicks the config cannot make - but
# they are named in the verdict so a green line cannot hide an unregistered
# library.
if [ "$res" = 0 ] && [ "$skips" = 0 ]; then
  if [ "$todos" = 0 ]; then
    echo "GATE: all checks passed"
  else
    echo "GATE: all checks passed - $todos manual TODO(s) listed above still open"
  fi
elif [ "$res" = 0 ]; then
  echo "GATE: INCOMPLETE - $skips check(s) skipped; run sudo -v and re-run before loading games"
  res=1
else
  echo "GATE: failures above - fix before loading games"
fi
echo
echo "Manual steps left (per account, in the desktop session):"
echo "  Steam -> Settings -> Storage -> Add Drive -> /data/steam/<user>"
echo "  Quake3e: put pak0.pk3 et al. into /data/shared/quake3/baseq3, then"
echo "    quake3e +set fs_basepath /data/shared/quake3 +set fs_homepath ~/.q3a"
echo "  Lutris: install to /data/lutris/<user>; runners and prefixes stay in ~/.local/share/lutris"
echo
echo "Then: launch one Proton title from two accounts. A 'pfx is not owned by you'"
echo "error means a library is shared - the per-account layout is the point of this design."
# The verdict must be the exit status: a `show`/`echo` chain would otherwise leave
# the script's status at 0, so `sh scripts/data-volume-verify.sh && next-step`
# proceeded straight through a failing gate.
exit "$res"
