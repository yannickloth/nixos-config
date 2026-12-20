#!/bin/sh
# Install the CachyOS-side host tuning for laptop-p16 (see README.md).
#
#   sudo ./install.sh [--apply-hugepages]   # one-shot bootstrap of /etc
#   ./install.sh --check                    # no root: is /etc in sync with here?
#
# Run this once per CachyOS install, and again after you edit one of the
# conf/json files below: it *copies* into /etc, it does not symlink, so the
# repo and the host can drift. Nothing else in this repo applies it -- in
# particular `home-manager switch` never touches /etc -- which is the whole
# reason the script exists: on CachyOS no NixOS module declares this state.
# (After the migration to NixOS it is all declarative and this directory
# becomes history; see hosts/laptop-p16/*.nix and README.md.)
#
# The hugetlb reservation is NOT applied live by default: reserving 48 GiB of
# contiguous 2 MiB pages while Strata already holds its ~47 GiB pinned arena can
# stall the machine in memory compaction. It is reserved by systemd-sysctl at
# boot instead (before Strata starts). Pass --apply-hugepages to force it now.
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

# source (in this directory) : destination (on the host)
files='
99-strata-hugepages.conf:/etc/sysctl.d/99-strata-hugepages.conf
99-strata-memlock.conf:/etc/security/limits.d/99-strata-memlock.conf
user@.service.d/99-strata-memlock.conf:/etc/systemd/system/user@.service.d/99-strata-memlock.conf
policies.json:/etc/firefox/policies/policies.json
'

# --check: compare what is installed with what is committed, so it is obvious
# when the host needs the script run again. Needs no root.
check() {
  rc=0
  for f in $files; do
    src=$here/${f%%:*}
    dst=${f#*:}
    if [ -e "$dst" ] && cmp -s "$src" "$dst"; then
      printf '  ok       %s\n' "$dst"
    elif [ -e "$dst" ]; then
      printf '  DIFFERS  %s\n' "$dst"
      rc=1
    else
      printf '  MISSING  %s\n' "$dst"
      rc=1
    fi
  done
  if [ $rc -eq 0 ]; then
    printf 'in sync with %s\n' "$here"
  else
    printf '\nrun: sudo %s/install.sh\n' "$here"
  fi
  exit $rc
}

if [ "${1:-}" = "--check" ]; then
  check
fi

for f in $files; do
  install -Dm644 "$here/${f%%:*}" "${f#*:}"
done

# Deliberately NOT `sysctl --system` here: that would apply
# vm.nr_hugepages=22528 live, which can stall in memory compaction while
# Strata holds its pinned arena. It is reserved by systemd-sysctl at boot.
# The memlock drop-in takes effect on daemon-reload + the next login/reboot.

case "${1:-}" in
  --apply-hugepages)
    # May take a while (and compact memory) while the arena is pinned.
    sysctl -w vm.nr_hugepages=22528
    ;;
  *)
    printf '%s\n' \
      "host tuning installed." \
      "The 22528-page hugetlb reservation applies at next boot (or run" \
      "  sudo sysctl -w vm.nr_hugepages=22528" \
      "now, accepting a possible stall). Re-login or reboot for the memlock limits." \
      "Firefox policies: restart Firefox to pick up /etc/firefox/policies/policies.json."
    ;;
esac

systemctl daemon-reload
