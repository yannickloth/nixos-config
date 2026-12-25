#!/bin/sh
# Install the CachyOS-side host tuning for laptop-p16 (see README.md).
#
#   sudo ./install.sh          # one-shot bootstrap of /etc and hugetlb release
#   ./install.sh --check       # no root: is /etc in sync with here?
#
# Run this once per CachyOS install, and again after you edit one of the
# conf/json files below: it *copies* into /etc, it does not symlink, so the
# repo and the host can drift. Nothing else in this repo applies it -- in
# particular `home-manager switch` never touches /etc -- which is the whole
# reason the script exists: on CachyOS no NixOS module declares this state.
# (After the migration to NixOS it is all declarative and this directory
# becomes history; see hosts/laptop-p16/*.nix and README.md.)
#
# 99-strata-hugepages.conf sets vm.nr_hugepages=0: NemoChonk uses cudaHostAlloc
# pinned RAM, not MAP_HUGETLB, so the pool is released live here as well.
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

# Release any hugetlb pages reserved by an older install. Setting the pool to
# zero is safe while an engine runs: it frees pages, it does not compact.
sysctl -w vm.nr_hugepages=0 >/dev/null 2>&1 || true

# Deliberately NOT `sysctl --system` here: the rest of the sysctl files can be
# applied directly, but the memlock drop-in takes effect on daemon-reload +
# the next login/reboot.
printf '%s\n' \
  "host tuning installed." \
  "hugetlb pool set to 0 pages (NemoChonk does not use MAP_HUGETLB)." \
  "Re-login or reboot for the memlock limits." \
  "Firefox policies: restart Firefox to pick up /etc/firefox/policies/policies.json."

systemctl daemon-reload
