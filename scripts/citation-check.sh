#!/bin/sh
# citation-check.sh - every numeric citation in this repo must point at lines that
# exist in a file that name can legitimately denote.
#
# Why this exists: the audit rounds of one change repeatedly produced citations that
# read well and were off - a range past the end of a 134-line file, a comment line
# quoted as code, a range that shifted by one after an edit, a citation of a file that
# is not in the tree at all. Nobody settles that by reading; it is mechanical: a
# citation names a file and lines, and files have a length.
#
# What is recognised (one token, split on space/backtick/paren/pipe/comma/quote):
#   path/to/file.nix:NNN         repo-relative path
#   file.nix:NNN-NNN             bare basename
#   tasks/filesystems/btrfs.nix:NNN-NNN    a nixpkgs module, resolved under $PIN_NIXPKGS
#   nixos-generate-config.pl:NNN           any file of a pin, by basename
#   main.rs:NNNN-NNNN            the activation program's source, resolved under $PIN_STC
#   age.nix:NNN-NNN              the agenix module, resolved under $PIN_AGENIX
#   :NNN and :NNN                bare ranges, bound to the closest preceding filename
#                                on the same line (the repo's "`file.nix`: at `:NNN`" form)
#
# Offences (exit 1):
#   - the cited lines are past the end of every file the name denotes;
#   - the name's first path component is a top-level directory of this repo (so the
#     citation claims a file of this repo) and git does not track any such file.
# Reported, not failed: citations nothing can read - a bare basename with no match, or
# a path rooted in somebody else's project (`strata_cli/launch/runner.py`, line 746,
# an upstream source). Those are printed and counted as UNGUARDED. They are counted as UNGUARDED and
# printed, because "the gate covers the repo" must never be read as "every citation was
# checked". Make a citation guarded by naming the pin file's basename, and make a
# historical number prose.
#
# Known limits, stated so a green run is never read as "the citations are right":
#   - It checks LENGTH, not meaning. A citation pointing at an unrelated line passes
#     ; only a reader settles whether the cited text says what is claimed.
#   - It only sees the shapes above. "line 160 of some.nix", ranges written with
#     spaces, and ranges that continue onto the next line are invisible; that is why
#     historical numbers are written as prose in this repo.
#   - A bare basename is satisfied by ANY tracked repo file of that name, and by any
#     file of a pin. A name with a `/` in it must line up path-tail-exactly with a
#     tracked repo file or with a path inside a pin. Both rules are what let a citation
#     of a pinned module be judged against the pinned module and not a same-named repo
#     file - and both are how a citation can pass by naming the wrong file. Write repo
#     citations as the repo-relative path.
#   - Repo directory names collide with nixpkgs' own tree: `services/databases/
#     postgresql.nix` (a nixpkgs module) has a first component that is also a repo
#     directory, so a path citation is settled by exact paths, not by the first
#     component - the top-level-directory test only decides what an *unresolvable*
#     name means.
#   - A bare range binds to the last filename on the same line. A sentence that names
#     file A and then cites ":166" about file B is read as a citation of A - write the
#     file name next to every range.
#   - Illustrative placeholders are written with NNN (e.g. `some.nix:NNN-NNN`), which
#     is not numeric and is skipped. A placeholder with digits is checked, and fails.
#
# Run:      sh scripts/citation-check.sh
# Full:     PIN_NIXPKGS=/nix/store/<hash>-source \
#           PIN_STC=/nix/store/<hash>-switch-to-configuration-ng \
#           PIN_AGENIX=/nix/store/<hash>-agenix-source \
#           sh scripts/citation-check.sh
# Exit 0 = every checked citation lands inside its file and no repo-style citation
# names a missing file; 1 = offenders printed.
set -eu

repo=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$repo"
pin=${PIN_NIXPKGS:-}
stc=${PIN_STC:-}
agenix=${PIN_AGENIX:-}

if git rev-parse --git-dir >/dev/null 2>&1; then
  tracked=$(git ls-files)
else
  tracked=$(find . -type f \( -name '*.nix' -o -name '*.md' -o -name '*.sh' \) | sed 's|^\./||')
fi

# The repo's own top-level directories. A citation whose first component is one of
# these claims to be a file of this repo, so an unresolvable one is an offence; a name
# outside them (an upstream project's own source tree) is reported as UNGUARDED, which
# is the honest label for "the gate cannot read that".
repo_top=$(printf '%s\n' "$tracked" | sed -n 's|^\([^/]*\)/.*$|\1|p' | sort -u)

# One index of the pins, built once: resolving citations is the whole job here, and a
# `find` per citation over a nixpkgs source tree is the slow way to do it.
pin_index=""
for p in "$pin" "$stc" "$agenix"; do
  [ -n "$p" ] && [ -d "$p" ] && pin_index="$pin_index
$(find "$p" -type f -name '*.*' 2>/dev/null)"
done
pin_index=$(printf '%s\n' "$pin_index" | grep . || true)

# 1. every citation, with the site that contains it. The awk pass carries the last
#    filename seen on the line, so a bare ":166" binds to the file its sentence names.
candidates=$(
  printf '%s\n' "$tracked" | while IFS= read -r src; do
    [ -f "$src" ] || continue
    awk -v SRC="$src" '
      {
        n = split($0, toks, /[ (`|,"]/)
        last = ""
        for (i = 1; i <= n; i++) {
          t = toks[i]
          sub(/[.)`]+$/, "", t)
          if (match(t, /\.(nix|md|sh|pl|rs|json|py|c|txt):[0-9]+(-[0-9]+)?$/)) {
            c = index(t, ":")
            print SRC " " NR " " substr(t, 1, c - 1) " " substr(t, c + 1)
            last = substr(t, 1, c - 1)
            continue
          }
          if (match(t, /^:[0-9]+(-[0-9]+)?$/) && last != "") {
            print SRC " " NR " " last " " substr(t, 2)
            continue
          }
          if (match(t, /\.(nix|md|sh|pl|rs|json|py|c|txt)$/)) {
            last = t
          }
        }
      }
    ' "$src"
  done
)

# 2. every reading a citation can denote. Repo files come from git's index, never from
#    a `find` over the working tree: gitignored checkouts (.opencode/node_modules and
#    friends) hold same-named files that would satisfy citations no repo file backs.
candidates_for() {
  name=$1
  site=$2
  base=${name##*/}
  # `./hardware-configuration.nix` names the file beside the citing file - the repo's
  # host modules cite their generated sibling that way, exactly as Nix imports it.
  case $name in
    ./*)
      dir=$(dirname "$site")
      dir=${dir#./}
      [ "$dir" = "." ] && dir=""
      printf '%s\n' "$tracked" | grep -x "${dir:+$dir/}${name#./}" 2>/dev/null || true
      return 0
      ;;
  esac
  case $name in
    */*)
      # A name with a `/` in it names ONE file. Match it exactly - as a repo path, or as
      # a path inside a pin. Matching it by basename too would let a citation of
      # a repo path like apps/<gone>.nix pass because some unrelated file of the same
      # basename, elsewhere in the tree, is long enough - the exact defect this check
      # exists to catch.
      printf '%s\n' "$tracked" | grep -x -e "$name" -e "./$name" 2>/dev/null || true
      # Pinned sources are addressed by their path inside the source tree, so the name
      # has to match a path's tail exactly (`services/databases/postgresql.nix` is
      # <nixpkgs>/nixos/modules/services/databases/postgresql.nix). Tail-exact, not
      # basename-exact: the full relative path must line up.
      if [ -n "$pin_index" ]; then
        esc=$(printf '%s' "$name" | sed 's/[.[\*^$]/\\&/g')
        printf '%s\n' "$pin_index" | grep -x -e "$pin/$name" -e ".*/$esc" 2>/dev/null || true
      fi
      ;;
    *)
      # A bare basename legitimately denotes several files (the repo's `btrfs.nix` and
      # the pinned nixpkgs `tasks/filesystems/btrfs.nix`); the caller accepts a pass if
      # any reading has the lines.
      printf '%s\n' "$tracked" | grep -x -e "$name" -e "./$name" -e ".*/$base" 2>/dev/null || true
      [ -n "$pin_index" ] && printf '%s\n' "$pin_index" | grep -F "/$base" 2>/dev/null || true
      ;;
  esac
}

off_file=$(mktemp)
ungr_file=$(mktemp)
trap 'rm -f "$off_file" "$ungr_file"' EXIT

printf '%s\n' "$candidates" | while IFS=' ' read -r site line name range; do
  [ -n "${name:-}" ] || continue
  base=${name##*/}
  start=${range%%-*}
  case $range in
    *-*) end=${range#*-} ;;
    *) end=$start ;;
  esac
  targets=$(candidates_for "$name" "$site" | sort -u)
  if [ -z "$targets" ]; then
    top=$(printf "%s" "$name" | sed -n "s|^\([^/]*\)/.*$|\1|p")
    # Offence when the name claims a repo file: its first component is a directory of
    # this repo, or its basename is a file this repo tracks - a prefix typo (a `role/`
    # for `roles/`) or a deleted file with a same-named sibling elsewhere, neither of
    # which may read as a pass.
    # The basename test is for a one-directory prefix typo (`role/x.nix` for `roles/x.nix`),
    # so it only applies to a two-component name. Deeper names nothing supplies are
    # somebody else's tree (a plugin's `skills/<name>/SKILL.md`), and a repo-tracked file
    # that happens to share the basename must not turn that into a repo offence.
    comps=$(printf '%s' "$name" | awk -F/ '{print NF}')
    if { [ -n "$top" ] && printf "%s\n" "$repo_top" | grep -qx "$top"; } ||
       { [ "$comps" = 2 ] && printf '%s\n' "$tracked" | grep -qx ".*/$base"; }; then
      printf "OFF  site %s:%s cites %s:%s - names a file of this repo (%s/), which is not in git\n" \
        "$site" "$line" "$name" "$range" "$top" >> "$off_file"
    else
      printf "UNGUARDED  site %s:%s cites %s:%s - the name resolves to no file this check can read\n" \
        "$site" "$line" "$name" "$range" >> "$ungr_file"
    fi
    continue
  fi
  ok=0
  while IFS= read -r file; do
    [ -f "$file" ] || continue
    last=$(wc -l < "$file" | tr -d ' ')
    if [ "$start" -ge 1 ] && [ "$end" -le "$last" ]; then ok=1; break; fi
  done <<EOF
$targets
EOF
  [ "$ok" = 1 ] && continue
  printf 'OFF  site %s:%s cites %s:%s - no reading of that name has those lines (readings: %s)\n' \
    "$site" "$line" "$name" "$range" "$(printf '%s' "$targets" | tr '\n' ' ')" >> "$off_file"
done

n_tot=$(printf '%s\n' "$candidates" | grep -c .)
[ -s "$off_file" ] && cat "$off_file"
[ -s "$ungr_file" ] && cat "$ungr_file"
n_off=$( [ -s "$off_file" ] && grep -c . "$off_file" || echo 0)
n_ungr=$( [ -s "$ungr_file" ] && grep -c . "$ungr_file" || echo 0)

printf 'citation-check: %s citations checked, %s offenders, %s unguarded (bare names no readable file backs)\n' \
  "$n_tot" "$n_off" "$n_ungr"
[ "$n_off" = 0 ] || exit 1
exit 0
