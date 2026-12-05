#!/bin/sh
# Stage 1 of the /data rollout on desktop-leto: make the root filesystem's /data
# empty, so mounting the HDD there hides nothing. Full plan:
# ops/plans/2026-12-04-desktop-leto-data-volume.md
#
# Run from the repo root:  sh scripts/data-volume-prepare.sh
#
# Every step is echoed before it runs and the script stops on the first failure.
# Nothing here deletes data: the cluster is copied, verified, then moved. Needs
# sudo for the root steps. Run the validate-command gate on the privileged
# commands first.
#
# pipefail is a bash option: on NixOS /bin/sh is bash, and the repo's CI check
# runs shellcheck with -s bash (flake.nix, checks.scripts-syntax).
set -euo pipefail

fail() { echo "STOP: $*" >&2; exit 1; }
run() { echo "+ $*"; "$@"; }

[ "$(hostname)" = "desktop-leto" ] || fail "not on desktop-leto ($(hostname))"

echo "== 1. identity of the disk that is about to be mounted at /data =="
lsblk -o NAME,SIZE,TYPE,FSTYPE,UUID /dev/sda
run sudo blkid /dev/sda1
echo "-- mapper (open it if this says it is missing) --"
ls -l /dev/mapper/luks-af4c506e-4f7f-411d-a678-6f8097104daf 2>/dev/null \
  || fail "no mapper: cryptsetup open /dev/sda1 luks-af4c506e-4f7f-411d-a678-6f8097104daf"

echo "== 2. nothing may be mounted at /data today =="
if findmnt /data >/dev/null 2>&1; then
  fail "/data is already a mount point - do not stack a mount on it"
fi
ls -la /data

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
run sudo systemctl stop postgresql.service
run sudo rsync -aHAX /data/postgres/ "$dest/copy/"
echo "-- copy verification (rsync must succeed and report no differing files) --"
diff_log="${TMPDIR:-/tmp}/pg-copy-$$.diff"
if ! sudo rsync -aHAXn --delete /data/postgres/ "$dest/copy/" >"$diff_log"; then
  fail "the verification run itself failed, refusing to move (see $diff_log)"
fi
if [ -s "$diff_log" ]; then
  fail "copy differs, refusing to move the cluster (see $diff_log)"
fi
run sudo mv /data/postgres "$dest/original-$(date +%F)"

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
echo "Stage 1 done. Next, from the repo root (plan §5 items 5-7):"
echo "  # 5. MOUNT /data BEFORE THE SWITCH. Switching with /data unmounted fails"
echo "  #    (the switch re-runs tmpfiles after local-fs.target, a failed job is"
echo "  #    exit 4) and creates the layout as plain directories on the SSD that"
echo "  #    the mount then hides, with no subvolumes ever created."
echo "  #    Release any desktop auto-mount of the volume first:"
echo "  udisksctl unmount -b /dev/mapper/luks-af4c506e-4f7f-411d-a678-6f8097104daf"
echo "  #    then open the volume if the mapper is gone, and mount it:"
echo "  ls /dev/mapper/luks-af4c506e-4f7f-411d-a678-6f8097104daf \\"
echo "    || sudo cryptsetup open /dev/sda1 luks-af4c506e-4f7f-411d-a678-6f8097104daf"
echo "  sudo mount -t btrfs -o subvolid=5,noatime,compress=zstd \\"
echo "    /dev/mapper/luks-af4c506e-4f7f-411d-a678-6f8097104daf /data"
echo "  findmnt /data                                        # must show the mapper"
echo "  # 6. apply"
echo "  sudo nixos-rebuild switch --flake .#desktop-leto   # validate-command first"
echo "  # 7. reboot"
echo "  sudo reboot                                        # three passphrase prompts"
echo "then: sh scripts/data-volume-verify.sh"
echo
echo "Rollback (do this BEFORE booting any older generation: an older generation"
echo "starts postgresql.service, finds /data/postgres/18 empty and runs initdb into"
echo "it, which silently creates a fresh empty cluster - postgresql.nix:769-777):"
echo "  sudo systemctl stop postgresql.service"
echo "  sudo mv $dest/original-<date> /data/postgres && sudo systemctl start postgresql.service"
