#!/bin/sh
# citation-check.sh - every numeric citation in this repo must point at lines that
# exist in a file that name can legitimately denote.
#
# Why this exists: the audit rounds of one change repeatedly produced citations that
# read well and were off - a range outside a 134-line file, a comment line quoted as
# code, a range that shifted by one after an edit. Nobody settles that by reading; it
# is mechanical: a citation names a file and lines, and files have a length.
#
# Checked shapes:
#   hosts/x/y.nix:12-15        repo-relative path
#   y.nix:12                   bare basename, resolved by repo lookup
#   tasks/filesystems/btrfs.nix:128-146   a nixpkgs module, resolved under $PIN_NIXPKGS
# A citation PASSES if any reading lands inside that file's length: this repo has
# services/postgresql.nix and the pinned nixpkgs declares
# services/databases/postgresql.nix, so `postgresql.nix:768-778` is satisfied by the
# pinned file and must not be judged against the repo's 209-line module.
# Skipped: citations whose name resolves to no reachable file (man pages, store
# paths, URLs), and citations without a number.
#
# Run:      sh scripts/citation-check.sh
# Full:     PIN_NIXPKGS=/nix/store/<hash>-source \
#           PIN_STC=/nix/store/<hash>-switch-to-configuration-ng \
#           sh scripts/citation-check.sh
# Exit 0 = all citations land inside their files; 1 = offenders printed.
#
# Known limits, stated so a green run is never read as "the citations are right":
#   - It checks LENGTH, not meaning. `file.nix:120` pointing at an unrelated line passes;
#     only a human (or an audit round) settles whether the cited text says what is claimed.
#   - It only sees the shape `name.ext:number[-number]` as one token. "line 160 of
#     some.nix", "some.nix:120 - 135" (with spaces), and ranges written as ":120, :135"
#     are invisible to it, which is why prose history is written as prose in this repo.
#   - A bare basename is satisfied by ANY file of that name (repo file, pinned nixpkgs
#     module, activation main.rs). That is what stops a correct pinned-source citation from
#     being judged against a same-named repo module, and it also lets a citation pass by
#     naming the wrong file. Write repo citations as a repo-relative path.
#   - Citations inside Nix strings and heredocs are scanned like any other line; a
#     citation that is only generated text (a message shown to a user) is checked too.
set -eu

repo=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$repo"
pin=${PIN_NIXPKGS:-}
stc=${PIN_STC:-}

if git rev-parse --git-dir >/dev/null 2>&1; then
  files=$(git ls-files '*.nix' '*.md' '*.sh')
else
  files=$(find . -type f \( -name '*.nix' -o -name '*.md' -o -name '*.sh' \) | sed 's|^\./||')
fi

# 1. every citation, with the site that contains it
candidates=$(
  printf '%s\n' "$files" | while IFS= read -r src; do
    [ -f "$src" ] || continue
    awk -v SRC="$src" '
      {
        n = split($0, toks, /[ (`|,"]/)
        for (i = 1; i <= n; i++) {
          t = toks[i]
          sub(/[.)`]+$/, "", t)
          if (match(t, /\.(nix|md|sh|pl|rs|json|py|c|txt):[0-9]+(-[0-9]+)?$/)) {
            print SRC " " t
          }
        }
      }
    ' "$src"
  done
)

# 2. every reading a citation could denote
candidates_for() {
  name=$1
  [ -f "$name" ] && printf '%s\n' "$name"
  [ -f "./$name" ] && printf '%s\n' "./$name"
  if [ -n "$pin" ]; then
    for cand in "$pin/nixos/modules/$name" "$pin/nixos/lib/$name" "$pin/$name" "$pin/nixos/$name"; do
      [ -f "$cand" ] && printf '%s\n' "$cand"
    done
  fi
  if [ "${name##*/}" = "main.rs" ] && [ -n "$stc" ] && [ -f "$stc/src/main.rs" ]; then
    printf '%s\n' "$stc/src/main.rs"
  fi
  find . -type f -name "${name##*/}" 2>/dev/null | sed 's|^\./||'
  # a bare basename naming a nixpkgs module lives somewhere under the pinned tree:
  # `postgresql.nix` is services/databases/postgresql.nix, `tmpfiles.nix` is
  # system/boot/systemd/tmpfiles.nix, and judging those against a same-named repo
  # file is how a correct citation looks like a broken one.
  if [ -n "$pin" ]; then
    find "$pin/nixos" "$pin/lib" -type f -name "${name##*/}" 2>/dev/null
  fi
}

off_file=$(mktemp)
n_tot=$(printf '%s\n' "$candidates" | grep -c . || true)

printf '%s\n' "$candidates" | while IFS=' ' read -r site citation; do
  [ -n "${citation:-}" ] || continue
  name=${citation%:*}
  range=${citation##*:}
  start=${range%%-*}
  case $range in
    *-*) end=${range#*-} ;;
    *) end=$start ;;
  esac
  targets=$(candidates_for "$name" | sort -u)
  [ -n "$targets" ] || continue
  ok=0
  while IFS= read -r file; do
    [ -f "$file" ] || continue
    last=$(wc -l < "$file" | tr -d ' ')
    if [ "$start" -ge 1 ] && [ "$end" -le "$last" ]; then
      ok=1
      break
    fi
  done <<EOF
$targets
EOF
  [ "$ok" = 1 ] && continue
  printf 'OFF  site %s cites %s:%s-%s - no reading of that name has those lines (readings: %s)\n' \
    "$site" "$name" "$start" "$end" "$(printf '%s' "$targets" | tr '\n' ' ')" >> "$off_file"
done

n_off=0
if [ -s "$off_file" ]; then
  cat "$off_file"
  n_off=$(grep -c . "$off_file")
fi
rm -f "$off_file"
printf 'citation-check: %s numeric citations, %s out of range\n' "$n_tot" "$n_off"
[ "$n_off" = 0 ] || exit 1
exit 0
