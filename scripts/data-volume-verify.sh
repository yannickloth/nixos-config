#!/bin/sh
# Stage 3 of the /data rollout on desktop-leto: post-reboot gate checks. Full plan:
# ops/plans/2026-12-04-desktop-leto-data-volume.md
#
# Read-only. Run as nicky: sh scripts/data-volume-verify.sh
# The btrfs subvolume checks and the disk-health lines need root and call sudo
# themselves - so `sudo -v` first, otherwise they report SKIP (as nicky the
# subvolume ioctl is EPERM, and a check that cannot run must not report FAIL on
# a healthy volume, nor PASS on a broken one). The Studio and user-postgres
# checks read $HOME and the invoking user's systemd user manager, so running
# this under sudo would test root's (nonexistent) user manager and print a
# misleading PASS "for nicky".
#
# Each check prints PASS/FAIL. The tmpfiles `v` type falls back to a plain
# directory silently, so the subvolume checks are gates, not wishes.
res=0
chk() { # name, command
  if eval "${2}" >/dev/null 2>&1; then echo "PASS  $1"; else echo "FAIL  $1"; res=1; fi
}
show() { echo "--- $1"; eval "${2}" 2>&1 | sed 's/^/    /'; }

[ "$(hostname)" = "desktop-leto" ] || echo "WARNING: not on desktop-leto"

show "/data mount"           "findmnt /data"
chk  "/data is btrfs"        "findmnt -n -o FSTYPE /data | grep -qx btrfs"
chk  "/data mounted at the fs-tree root" "findmnt -n -o OPTIONS /data | grep -q 'subvolid=5'"
chk  "/data is a real mount, not a directory" "findmnt -n -o SOURCE /data | grep -q luks-af4c506e"
# btrfs-progs 6.19 prints `ID <n> gen <n> top level <n> path <name>` in lower
# case, with no header line (verified against the binary's format string), so the
# pattern is `path <name>`.
# sudo-gated checks report SKIP when sudo needs a password and none was given:
# a check that cannot execute must not push the gate to FAIL (the operator would
# chase a phantom), and must not PASS.
need_sudo() { if sudo -n true 2>/dev/null; then return 1; else echo "SKIP  $1 (root: run sudo -v, then re-run)"; return 0; fi; }
skips=0
subvol_gate() {
  if ! need_sudo "$1 is a subvolume"; then
    skips=$((skips + 1))
  else
    chk "$1 is a subvolume" "sudo btrfs subvolume list /data | grep -q 'path $1'"
  fi
}
subvol_gate steam
subvol_gate lutris
if ! need_sudo "subvolume list"; then show "subvolume list" "sudo btrfs subvolume list /data"; fi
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
chk  "data-mountpoint ran"   "[ \"$(systemctl show -p ExecMainStatus --value data-mountpoint.service)\" = 0 ] && [ \"$(systemctl show -p ExecMainPID --value data-mountpoint.service)\" != 0 ]"
chk  "beesd@hdd running"     "systemctl is-active -q beesd@hdd.service"
chk  "beesd@btrfs running"   "systemctl is-active -q beesd@btrfs.service"
chk  "weekly scrub covers /data" "systemctl is-enabled -q btrfs-scrub-data.timer && systemctl cat btrfs-scrub-data.service | grep -q 'scrub start -B  */data'"
chk  "weekly scrub ordered behind /data" "systemctl show -p RequiresMountsFor --value btrfs-scrub-data.service | grep -qw /data"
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
echo "    pre-change commits), so the tree you switch IS the reverted config; and"
echo "    after that activation, remount /data (sudo mount /data): activating a"
echo "    config without the entry stops data.mount and mounts are never remade"
echo "    by the next switch, because unchanged units are not restarted"
echo "    (main.rs:1985-1996)."
echo "      sudo systemctl stop postgresql.service 2>/dev/null || true"
echo "      sudo systemctl stop beesd@hdd.service   # active+enabled: it keeps /data busy"
echo "      # close any Steam/Lutris session with a cwd under /data first, then:"
echo "      sudo umount /data"
echo "      sudo mkdir -p /data/postgres"
echo "      sudo mv /var/lib/postgres-pre-data/original-<date>/. /data/postgres"
echo "      sudo chown postgres:postgres /data/postgres; sudo chmod 0750 /data/postgres"
echo "      sudo nixos-rebuild switch --flake .#desktop-leto   # reverted: postgres back"
echo "    umount answers 'target is busy' while beesd@hdd runs (its ExecStart works on"
echo "    /data); the same wall hits a later switch that changes the /data mount"
echo "    options is a mount-unit RELOAD (main.rs:1993-1995: option change goes to"
echo "    units_to_reload, i.e. systemctl reload = mount -o remount), which needs no"
echo "    unbusy mount and succeeds with bees/Steam running. It fails only when btrfs"
echo "    refuses the option change - a failed job, which is exit 4. The bees stop"
echo "    above is for the umount path, not for that one."
echo "    Never activate an older generation before this - by boot entry, by"
echo "    --rollback, any way: it unmounts /data, creates /data/postgres{,/18} from"
echo "    its own tmpfiles rules and runs initdb into them."
show "bees index sizing"     "systemctl show -p MemoryMin -p LimitMEMLOCK beesd@hdd.service beesd@btrfs.service"
# These are checks, not printouts: a `show` never touches $res, so a hard-failing
# smartctl or usage report left "GATE: all checks passed" standing.
if sudo -n true 2>/dev/null; then
  show "disk health"        "sudo smartctl -H /dev/sda; sudo smartctl -A /dev/sda | grep -E 'Reallocated_Sector_Ct|Current_Pending_Sector|Spin_Retry_Count'"
  chk  "disk health readable" "sudo smartctl -H /dev/sda | grep -qi 'verified to be OK'"
  show "volume space"      "sudo btrfs filesystem usage -T /data"
  chk  "volume space readable" "sudo btrfs filesystem usage -T /data | grep -q 'Device'"
else
  echo "SKIP  disk health + volume space (root: run sudo -v, then re-run)"
  skips=$((skips + 2))
fi

# Unsloth Studio is disabled on this host. Its units live under `mkIf cfg.enable`
# in the home-manager module, so the switch stops generating them, and the
# EnvironmentFile override is gated as a whole attribute, so no empty unit file is
# written either. The unit file the Studio-enabled generation left behind is not
# wanted by any target, so it cannot start, but it should still be removed.
unit="$HOME/.config/systemd/user/unsloth-studio.service"
if systemctl --user is-enabled -q unsloth-studio.service 2>/dev/null; then
  echo "TODO  unsloth-studio.service is still enabled: systemctl --user disable --now unsloth-studio.service; rm $unit"
elif [ -e "$unit" ]; then
  echo "TODO  stale $unit from the Studio-enabled generation: rm $unit; systemctl --user daemon-reload"
else
  echo "PASS  no Studio user unit for $(id -un)"
fi
# The user manager is unreachable from a non-graphical session, and 2>/dev/null
# turns that into an empty table - a PASS with nothing measured. Anchor it.
chk  "no user postgres unit for nicky" "systemctl --user is-system-running >/dev/null 2>&1 && ! systemctl --user list-unit-files --no-legend 'postgresql*' | grep -q '^postgresql'"

# The games only live here once each account has registered its library. Steam
# owns ~/.config/Steam/libraryfolders.vdf, so this is checked, not configured.
for u in nicky aeiuno sven aaron; do
  d="/home/$u/.config/Steam/libraryfolders.vdf"
  # The account's home is 0700, so as another user every test on $d - readable,
  # writable, even -e - is EACCES, not "the file is absent". Test the home first,
  # otherwise the SKIP branch below is unreachable and all four accounts print
  # "has not started Steam yet".
  if [ ! -r "/home/$u" ]; then
    echo "SKIP  $u: /home/$u is not readable by $(id -un) - run this check as $u (Steam -> Settings -> Storage -> Add Drive -> /data/steam/$u)"
  elif [ -r "$d" ]; then
    if grep -q "/data/steam/$u" "$d"; then echo "PASS  steam library registered for $u";
    else echo "TODO  $u: Steam -> Settings -> Storage -> Add Drive -> /data/steam/$u"; fi
  elif [ -e "$d" ]; then
    # The account's home is 0700, so a non-root run gets EACCES, which is not
    # "Steam never started". Say which one it is, and how to check it.
    echo "SKIP  $u: libraryfolders.vdf exists but is not readable by $(id -un) - run this check as $u (Steam -> Settings -> Storage -> Add Drive -> /data/steam/$u)"
  else
    echo "TODO  $u has not started Steam yet (no libraryfolders.vdf)"
  fi
done

echo
# A gate that could not execute is not a pass: the subvolume gates are the whole
# point of this script (tmpfiles `v` falls back to a plain directory silently), so
# skipped root checks keep the gate closed until they run.
if [ "$res" = 0 ] && [ "$skips" = 0 ]; then
  echo "GATE: all checks passed"
elif [ "$res" = 0 ]; then
  echo "GATE: INCOMPLETE - $skips root check(s) skipped; run sudo -v and re-run before loading games"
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
