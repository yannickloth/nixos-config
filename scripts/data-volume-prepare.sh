#!/bin/sh
# Stage 1 of the /data rollout on desktop-leto: make the root filesystem's /data
# empty, so mounting the HDD there hides nothing. Full plan:
# ops/plans/2026-12-04-desktop-leto-data-volume.md
#
# Run from the repo root:  sh scripts/data-volume-prepare.sh
#
# Every step is echoed before it runs and the script stops on the first failure.
# Nothing here deletes data: the cluster is copied, verified, then moved. Needs
# sudo for the root steps.
#
# SINGLE USE. It runs *before* the config is applied, and it is not idempotent in
# the interesting parts: after stage 1 the cluster source is gone, the
# postgresql unit is gone and the /data directories are gone. The steps that
# depend on those are now guarded (STOP-free SKIPs) so a re-run reports what it
# skipped instead of dying under `set -e`; the handout at the end is what you run
# after it. Run the validate-command gate on the privileged
# commands first.
#
# pipefail is a bash option: on NixOS /bin/sh is bash, and the repo's CI check
# runs shellcheck with -s bash (flake.nix, checks.scripts-syntax).
set -euo pipefail

fail() { echo "STOP: $*" >&2; exit 1; }
run() { echo "+ $*"; "$@"; }

[ "$(hostname)" = "desktop-leto" ] || fail "not on desktop-leto ($(hostname))"

echo "== 1. identity of the volume that is about to be mounted at /data =="
# Read-only, and with NO sudo: every privileged step of this script sits after the
# /data state check in step 2, so a re-run in the migrated state reports why it
# refuses to run instead of stopping at a password prompt. The *disk* is derived
# from the mapper in step 4, where sudo is already legitimate - unprivileged
# `lsblk -no PKNAME` on a mapper is EMPTY (measured), so a device name cannot be
# derived without root, and this script does not hardcode one.
mapper=/dev/mapper/luks-af4c506e-4f7f-411d-a678-6f8097104daf
lsblk -o NAME,SIZE,TYPE,FSTYPE,UUID "$mapper" 2>/dev/null \
  || echo "  $mapper is not open - step 1 cannot name the volume yet"
echo "-- mapper (open it if the line above says it is missing) --"
ls -l "$mapper" 2>/dev/null \
  || fail "no mapper: cryptsetup open /dev/sda1 luks-af4c506e-4f7f-411d-a678-6f8097104daf"

echo "== 2. nothing may be mounted at /data today =="
# Checked with read-only commands, and BEFORE any sudo step: this is the state a
# re-run lands in after the change is applied, and a script that reaches the root
# steps first stops at the password prompt instead of telling the operator why it
# must not run.
if findmnt /data >/dev/null 2>&1; then
  fail "/data is already a mount point ($(findmnt -n -o SOURCE /data)) - do not stack a mount on it. If that is the luks-af4c506e mapper, stage 1 and the config are already applied: this script runs once, before the change, and has nothing to do now (see plan §5 for what comes next)"
fi
ls -la /data
part=$(sudo lsblk -no PKNAME "$mapper" | head -1)   # dm -> partition (e.g. sda1)
disk=$(sudo lsblk -no PKNAME "/dev/$part" | head -1)  # partition -> whole disk (e.g. sda)
echo "-- volume partition: /dev/$part on /dev/$disk (derived from the mapper) --"
run sudo blkid "/dev/$part"
run sudo smartctl -H "/dev/$disk" || echo "  SMART self-assessment FAILED - read the SMART values (plan section 5, stage 3 item 13)"

echo "== 3. postgres: stop it, copy the cluster, verify, move it out of the mount point =="
if systemctl is-active postgresql.service >/dev/null 2>&1; then
  echo "postgresql.service is active - its data has to leave /data before the switch"
fi
echo "-- current connections to :5432 (laptop-p16 runs its own cluster, this is only this host) --"
ss -tnp 2>/dev/null | grep 5432 || echo "  none"
echo "-- nicky's user-level cluster, if the session runs one: stop it too --"
if systemctl --user is-active --quiet postgresql.service 2>/dev/null; then
  echo "+ systemctl --user stop 'postgresql*'"
  systemctl --user stop 'postgresql*'
fi
# Both destinations are on the root filesystem and OUTSIDE the mount point. The
# precondition of this whole change is that /data is empty when data.mount lands
# on it, so nothing may be parked inside /data.
dest=/var/lib/postgres-pre-data
run sudo mkdir -p "$dest/copy"
if systemctl list-unit-files --no-legend postgresql.service 2>/dev/null | grep -q '^postgresql'; then
  run sudo systemctl stop postgresql.service
else
  echo "SKIP: no postgresql.service (this change removes the unit)"
fi
if [ -d /data/postgres ]; then
  run sudo rsync -aHAX /data/postgres/ "$dest/copy/"
else
  echo "SKIP: /data/postgres is absent - nothing to copy (the trees are in $dest)"
fi
echo "-- copy verification (rsync must succeed and report no differing files) --"
diff_log="${TMPDIR:-/tmp}/pg-copy-$$.diff"
# Guarded: with the config applied (or after a previous run) the source is gone
# and the unit does not exist; under `set -e` an unguarded `systemctl stop` of an
# absent unit and an rsync of a missing source abort the script.
if systemctl list-unit-files --no-legend postgresql.service 2>/dev/null | grep -q '^postgresql'; then
  run sudo systemctl stop postgresql.service
else
  echo "SKIP: no postgresql.service (already stopped by this change, or never present)"
fi
if [ -d /data/postgres ]; then
  if ! sudo rsync -aHAXn --delete /data/postgres/ "$dest/copy/" >"$diff_log"; then
    fail "the verification run itself failed, refusing to move (see $diff_log)"
  fi
  if [ -s "$diff_log" ]; then
    fail "copy differs, refusing to move the cluster (see $diff_log)"
  fi
  run sudo mv /data/postgres "$dest/original-$(date +%F)"
else
  echo "SKIP: /data/postgres is absent - the cluster has already been moved (see $dest)"
fi

echo "== 4. Unsloth Studio / Studio container storage (verified empty on this host) =="
for d in /data/unsloth /data/containers; do
  if [ -d "$d" ]; then
    [ -z "$(ls -A "$d" 2>/dev/null)" ] || fail "$d is not empty - inspect it before removing"
    run sudo rmdir "$d"
  fi
done

echo "== 5. /data is now empty (except nothing): the cluster lives outside the mount point =="
ls -la /data
echo "-- preserved trees --"
ls -la "$dest"
echo
echo "Stage 1 done. Next, from the repo root (plan section 5, items 5-8):"
echo "  # 5. apply as a boot entry; 6. CONFIRM THE BOOT DEFAULT; 7. reboot. 'boot' builds the generation,"
echo "  #      installs it as the boot-loader default and does NOT activate"
echo "  #      (switch-to-configuration-ng main.rs:110-116, :1847-1850, Boot exits"
echo "  #      at :1863-1865), so the LUKS open, data-mountpoint, data.mount and the"
echo "  #      tmpfiles subvolumes all run in the boot order they were written for."
echo "  sudo nixos-rebuild boot --flake .#desktop-leto   # validate-command first"
echo "  sudo cat /boot/loader/loader.conf                # 6: the DEFAULT lives here (not in entries/)"
echo "  sudo reboot                                      # 7: one prompt IF root/swap/data share one (unmeasured - a mismatch prompts twice)"
echo "  # 8. gate checks (after sudo -v: a cached ticket is required)"
echo "  sh scripts/data-volume-verify.sh                 # as nicky, AFTER sudo -v (cached ticket required)"
echo
echo "  Switching instead of rebooting needs /data mounted first: the switch re-runs"
echo "  tmpfiles after local-fs.target (tmpfiles.nix:253-261) and a failed job is"
echo "  exit 4 (main.rs:2573-2578), which buries plain directories under the mount."
echo "  The full mount-first sequence, including the data.mount 'already mounted'"
echo "  recovery, is plan §5 'Why not switch first'."
echo
echo "Rollback (the order is measured - see plan §5 for why). With this config"
echo "applied /data IS the spindle, and a reverted config unmounts /data *and*"
echo "starts postgresql.service, whose preStart runs initdb into the empty"
echo "tmpfiles-created /data/postgres/18 (postgresql.nix:768-778):"
echo "Preconditions, in this order: revert the WORKING TREE first (git checkout of"
echo "the pre-change commits), so the tree you switch IS the reverted config; and"
echo "after that activation /data stays unmounted - a config without the entry"
echo "stops data.mount, and a unit whose generated text is unchanged is never"
echo "restarted (main.rs:1296-1322: compare_units returns Equal, the match does nothing),"
echo "so coming forward again is the boot+reboot path, not a switch."
echo "  sudo systemctl stop postgresql.service 2>/dev/null || true"
echo "  sudo systemctl stop beesd@hdd.service 2>/dev/null || true   # it keeps /data busy"
echo "  # close any Steam/Lutris session whose cwd is under /data first"
echo "  sudo umount /data"
echo "  sudo mkdir -p /data/postgres"
echo "  sudo mv $dest/original-<date>/. /data/postgres"
echo "  sudo chown postgres:postgres /data/postgres && sudo chmod 0750 /data/postgres"
echo "  sudo nixos-rebuild switch --flake .#desktop-leto   # reverted: postgres unit back"
echo "Never activate an older generation first (boot, boot entry, --rollback): it"
echo "unmounts /data, creates /data/postgres{,/18} from its own tmpfiles rules and"
echo "runs initdb into them."
