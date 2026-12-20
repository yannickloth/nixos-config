#!/bin/sh
# citation-check.sh - every numeric citation in this repo must point at lines that
# exist in a file that name can legitimately denote.
#
# Why this exists: the audit rounds of one change repeatedly produced citations that
# read well and were off - a range past the end of a 134-line file, a comment line
# quoted as code, a range that shifted by one (or by five) after an edit, a citation of
# a file that is not in the tree at all. Nobody settles that by reading; it is
# mechanical: a citation names a file and lines, and files have a length.
#
# What is recognised. Each line is first normalised for reading (`*`, `[`, `]`, `(`, `)`,
# `<`, `>` become spaces; `:NNN - NNN` becomes `:NNN-NNN`), then tokens are split on
# space/backtick/paren/pipe/comma/quote and trailing `.` `)` `;` `,` `:` `*` `]` are
# dropped. The recognised shapes:
#   path/to/file.nix:NNN         repo-relative path (and ./name, relative to the citing file)
#   file.nix:NNN-NNN             bare basename
#   tasks/filesystems/btrfs.nix  a nixpkgs module, by its path tail under $PIN_NIXPKGS
#   nixos-generate-config.pl:NNN any file of a pin, by basename
#   main.rs:NNNN-NNNN            the activation program's source, under $PIN_STC
#   switch-to-configuration-ng/src/main.rs:NNNN
#                                the same, named with the pin's store component as
#                                the first path component (the pin's directory is
#                                <hash>-<name>, so the tail carries a `-`, not a `/`)
#   age.nix:NNN-NNN              the agenix module, under $PIN_AGENIX
#   :NNN and :NNN                bare ranges, bound to the closest preceding filename
#                                on the same line (the repo's "`file.nix`: at `:NNN`" form)
#   anything shaped `name.ext:NNN` whose ext the check does not read (e.g. data.mount:NNN)
#   is reported as UNGUARDED: it is a citation the check cannot judge, and is never silent.
#
# Offences (exit 1):
#   - the cited lines are past the end of every file the name denotes;
#   - start > end (a reversed range, which cannot denote anything);
#   - the name's first path component is a top-level directory of this repo (so the
#     citation claims a file of this repo) and git does not track any such file - the
#     "cites a repo file that is gone" case, which the earliest version skipped silently;
#   - the name is a two-component name whose basename is a tracked repo file (a prefix
#     typo: a `role/` for `roles/`), at any depth when its last two components are
#     themselves a tracked repo path (`foo/roles/x.nix:NNN` is a repo file with junk
#     in front of it).
# Reported, not failed: citations nothing can read - a bare basename with no match, a
# path rooted in somebody else's project (`strata_cli/launch/runner.py`, line 746, is
# upstream strata's own source), a file name with a line number on an extension this
# check does not read - PATH-shaped names only: a bare `x.rst:12` is dropped, not
# reported, because it is indistinguishable from an option-path tail (`fstab.text:91`);
# write such a citation with a path. They are printed and counted as UNGUARDED, because
# "the gate covers the repo" must never be read as "every citation was checked". Make a
# citation guarded by naming the pin file's path, and make a historical number prose.
#
# Known limits, stated so a green run is never read as "the citations are right":
#   - It checks LENGTH, not meaning. A citation pointing at an unrelated line passes.
#     Two real cases from this change: `age.nix:162-164` cited the `agenixInstall`
#     activation snippet and landed on the `chownSecret` helper; and a fix that inserted
#     five comment lines above a unit script left the plan's "`:142-145`, the unit's
#     script" citation pointing at a comment. Read the cited lines:
#     sh scripts/citation-content-probe.sh file:LINE[-END] prints them (a review aid, no verdict).
#     A fix that inserts lines into a file must re-measure every citation of that file.
#   - It only sees the shapes above. "line 160 of some.nix" and ranges that continue onto
#     the next line are invisible; that is why historical numbers are written as prose.
#   - A bare basename is satisfied by ANY tracked repo file of that name, and by any file
#     of a pin. A name with a `/` in it must line up path-exactly: a tracked repo path, or
#     a pinned source whose whole relative path tail matches (`services/databases/
#     postgresql.nix` is <nixpkgs>/nixos/modules/services/databases/postgresql.nix). Both
#     rules are what let a citation of a pinned module be judged against the pinned module
#     and not a same-named repo file - and both are how a citation can pass by naming the
#     wrong file. Write repo citations as the repo-relative path, and write pinned
#     citations as the pinned path (a bare `bees.nix:124-125` means the nixpkgs module and
#     resolves to roles/bees.nix, where those lines are unrelated comment prose).
#   - Repo directory names collide with nixpkgs' tree: `services/databases/postgresql.nix`
#     (nixpkgs) starts with a component that is also a repo directory, so path citations
#     are settled by exact paths; the top-level-directory test only decides what an
#     unresolvable name means.
#   - A bare range binds to the last filename token on the same line. A sentence naming
#     file A and then citing ":NNN" about file B reads as a citation of A - put the file
#     name next to every range.
#   - Host and CI scan the same file set (the TEXT_EXT list below), from git's index on a
#     host and from a `find` over the source copy in a store-only checkout. In CI the
#     "names resolve from git's index" property is not in force: any file present in the
#     copy counts. That is the one host/CI asymmetry, and it is a property of the source
#     archive, not of this script.
#   - Illustrative placeholders are written with NNN (e.g. `some.nix:NNN-NNN`), which is
#     not numeric and is skipped. A placeholder with digits is checked, and fails.
#
# The pins are REQUIRED. Run:
#   PIN_NIXPKGS=$(nix flake metadata --json . --inputs-from . | jq -r .locks.nodes.nixpkgs.locked.dir)
#   PIN_STC=$(ls -d /nix/store/*-switch-to-configuration-ng) PIN_AGENIX=$(ls -d /nix/store/*-agenix-source) \
#     sh scripts/citation-check.sh
# (CI gets all three from the flake: `flake.nix`'s `checks.citations` passes
# PIN_NIXPKGS, PIN_STC, PIN_AGENIX.) Without them a run cannot judge any citation that
# names a pinned source, so it refuses to pretend: exit 2.
set -eu

repo=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$repo"
pin=${PIN_NIXPKGS:-}
stc=${PIN_STC:-}
agenix=${PIN_AGENIX:-}

if [ -z "$pin" ] || [ -z "$stc" ] || [ -z "$agenix" ] \
   || [ ! -d "$pin" ] || [ ! -d "$stc" ] || [ ! -d "$agenix" ]; then
  printf 'citation-check: PIN_NIXPKGS, PIN_STC and PIN_AGENIX are required (a run without them cannot judge citations that name pinned sources).\n' >&2
  printf '  PIN_NIXPKGS=<nixpkgs source> PIN_STC=<switch-to-configuration-ng source> PIN_AGENIX=<agenix source> sh scripts/citation-check.sh\n' >&2
  printf '  CI supplies all three from the flake (flake.nix, checks.citations).\n' >&2
  printf '  Each must be a non-empty, existing directory; a pin pointing at nothing\n' >&2
  printf '  silently removes every pinned citation - its only reading.\n' >&2
  exit 2
fi

# A pin directory that is not the source tree it names (a typo, a wrong store
# path, the repo itself) passes the directory test and silently empties every
# pinned citation's only reading - the same success-over-nothing class, one
# directory away. The STC and agenix sentinels are tree-unique (their pins are
# the only sources with src/main.rs and modules/age.nix). The nixpkgs one is
# NOT: every nixpkgs channel carries nixos/modules/tasks/filesystems.nix
# (measured: the repo's own second channel, nixpkgs-unstable 26.11, passes it),
# so a PIN_NIXPKGS pointing at the wrong channel would judge every pinned
# citation against the wrong version and exit 0. For the nixpkgs pin the
# identity check is by version: lib/.version must equal the channel this repo
# locks (flake.lock, the "nixpkgs" node's ref, "nixos-<ver>").
#
# Scope of the identity checks, stated plainly (round 23, A-M5): each pin is a
# store path, and a store path IS a content fingerprint - the same path name
# cannot hold different bytes. The pins carry no .git (measured), so no rev
# check is possible; the version check above pins the channel, and the
# sentinels below pin the tree shape (nixpkgs does carry the activation
# program's src/main.rs, but only nested under pkgs/by-name/sw/, not at its
# root - measured - so one tree cannot be handed in as more than one of the
# three pins). What is beyond this gate's authority: a flake.lock that swaps
# CONTENT under the same ref - that is a compromised lock, detectable by the
# lock's hashes, not by this script.
[ -f "$pin/nixos/modules/tasks/filesystems.nix" ] || {
  printf 'citation-check: PIN_NIXPKGS exists but has no nixos/modules/tasks/filesystems.nix - it is not the nixpkgs source tree it names.\n' >&2
  exit 2
}
[ -f "$stc/src/main.rs" ] || {
  printf 'citation-check: PIN_STC exists but has no src/main.rs - it is not the activation-program source it names.\n' >&2
  exit 2
}
[ -f "$agenix/modules/age.nix" ] || {
  printf 'citation-check: PIN_AGENIX exists but has no modules/age.nix - it is not the agenix source it names.\n' >&2
  exit 2
}
[ -f "$pin/lib/.version" ] || {
  printf 'citation-check: PIN_NIXPKGS has no lib/.version - it is not a nixpkgs source tree (or an implausibly old one).\n' >&2
  exit 2
}
pin_ver=$(cat "$pin/lib/.version")
lock_ver=$(awk '/^    "nixpkgs": \{/{f=1; next} f && /"ref"/ {print; exit}' flake.lock | sed -n 's/.*"ref": "\([^"]*\)".*/\1/p')
case $lock_ver in
  nixos-*) lock_ver=${lock_ver#nixos-} ;;
  *)
    printf 'citation-check: flake.lock names no nixos-<ver> ref for the nixpkgs input (got: %s) - the pin'\''s channel cannot be verified.\n' "${lock_ver:-<none>}" >&2
    exit 2
    ;;
esac
if [ "$pin_ver" != "$lock_ver" ]; then
  printf 'citation-check: PIN_NIXPKGS is nixpkgs %s but this repo locks nixos-%s - every pinned citation would be judged against the wrong channel.\n' "$pin_ver" "$lock_ver" >&2
  exit 2
fi

# The file set both modes scan. Kept identical on host and CI: a citation in a tracked
# file must be judged in both places, and binaries are not read in either.
TEXT_EXT='nix md sh json toml yaml yml conf txt pl rs c h py'

if git rev-parse --git-dir >/dev/null 2>&1; then
  ext_re=$(printf '%s|' $TEXT_EXT); ext_re=${ext_re%|}
  tracked=$(git ls-files | grep -E "\.($ext_re)$" || true)
else
  # Store-copy mode (`nix copy`'s source tree, no git). One `find -regex`, not a
  # generated `-name *.ext` list: round 19 measured that the earlier
  # `eval find ... -name *.$ext` form died in this mode - the globs expanded
  # against the repo root first, so eval received `( -o -name flake.nix
  # secrets.nix -o -name AGENTS.md infra.md … )`, a syntax error, and the scan
  # covered **zero** files while the run reported success-shaped output.
  # `-regex` needs no shell metacharacters, so nothing expands on the way.
  ext_re=$(printf '%s|' $TEXT_EXT); ext_re=${ext_re%|}
  tracked=$(find . -type f -regextype posix-extended \
    -regex ".*\.(${ext_re})" -print 2>/dev/null | sed 's|^\./||' || true)
  if printf '%s\n' "${tracked:-}" | grep -q ' '; then
    printf 'citation-check: the store-copy scan found a file name with a space; this scan splits on whitespace and would misparse it (the git-mode quoted-path guard is the same class).\n' >&2
    exit 2
  fi
fi

# `git ls-files` quotes a path that contains a space (`"a b.md"`), and this scan
# splits on whitespace, so such a name would be silently skipped in host mode.
# The repo has none; if one appears, say so loudly rather than scan past it.
if printf '%s\n' "${tracked:-}" | grep -q '^"'; then
  printf 'citation-check: git ls-files reported a quoted path (a file name with a space); this scan splits on whitespace and cannot read it reliably.\n' >&2
  exit 2
fi

# A scan that found no files is not a check: both auditors' highest-value attack on
# this gate was "make it report success over zero candidates", and the CI branch lived
# that way for a round (measured: an `eval find` line that died on a shell syntax
# error, stdout empty, `|| true` swallowing the failure, exit 0 with 0 citations).
if [ -z "$(printf '%s\n' "${tracked:-}" | grep .)" ]; then
  printf 'citation-check: the scan set is empty - nothing was checked, which is not a pass.\n' >&2
  exit 2
fi

# The repo's own top-level directories, from the **whole tree**, not from the scanned
# text subset: a citation naming `packages/…/foo.py` (a scannable-extension repo file)
# used to resolve against the TEXT_EXT list only, so a repo directory whose .py files
# are outside the scan made a tracked file look untracked - the offence branch firing
# on a fact inverse to the truth.
if git rev-parse --git-dir >/dev/null 2>&1; then
  repo_top=$(git ls-files | sed -n 's|^\([^/]*\)/.*$|\1|p' | sort -u)
else
  repo_top=$(find . -type f -print 2>/dev/null | sed -n 's|^\./\([^/]*\)/.*$|\1|p' | sort -u)
fi

# A truncated enumeration is not a pass either: this repo scans around 270 tracked
# text files, so a scan set below the declared floor of 100 means the enumeration
# died quietly (a partial checkout, a regex that matches nothing), not that the repo
# shrank.
n_files=$(printf '%s\n' "${tracked:-}" | grep -c . || true)
if [ "$n_files" -lt 100 ]; then
  printf 'citation-check: the scan set covers only %s files, below the declared floor of 100 (this repo scans around 270) - a truncated enumeration is not a pass.\n' "$n_files" >&2
  exit 2
fi

# One index of the pins, built once: resolving citations is the whole job here, and a
# `find` per citation over a nixpkgs source tree is the slow way to do it.
pin_index=""
for p in "$pin" "$stc" "$agenix"; do
  [ -n "$p" ] && [ -d "$p" ] && pin_index="$pin_index
$(find "$p" -type f -name '*.*' 2>/dev/null)"
done
pin_index=$(printf '%s\n' "$pin_index" | grep . || true)

# 1. every citation, with the site that contains it. The awk pass normalises the line for
#    reading, then carries the last filename token it saw, so a bare ":NNN" binds to the
#    file the sentence names.
candidates=$(
  printf '%s\n' "$tracked" | while IFS= read -r src; do
    [ -f "$src" ] || continue
    awk -v SRC="$src" '
      function judgeable(nm, e) {
        # host:port is not a citation (`127.0.0.1:5432`, `http://127.0.0.1:3080`).
        if (index(nm, "://") > 0) return 0
        lastc = nm; sub(/^.*\./, "", lastc)
        if (lastc ~ /^[0-9]+$/) return 0
        # extensions this check can read are judged; unit-file and archive names are
        # real files it cannot read (reported as UNGUARDED, never silent); a dotted
        # Nix option path (`networking.firewall:8080`, `…fstab.text:91`) is not a
        # citation at all - write `file.nix:NNN` for those.
        if (e ~ /^(nix|md|sh|pl|rs|json|py|c|txt)$/) return 1
        # Scanned extensions this check reads like citations; unit and archive
        # names it cannot read. Both routes report UNGUARDED and neither is silent,
        # so the "never silent" promise in the script header covers exactly the
        # extensions the scan set has.
        if (e ~ /^(toml|yaml|yml|conf|h)$/) return 1
        if (e ~ /^(mount|service|socket|target|timer|automount|gz|log)$/) return 1
        return 0
      }
      {
        line = $0
        gsub(/[*[\]<>()]/, " ", line)
        # `file.nix:NNN - NNN` (a range written with spaces) is one citation. Written
        # with an explicit loop: gawk 5.4 inserted ":\1-\2" literally for a
        # backreference replacement, measured, so no backreference is used here.
        while (match(line, /:[0-9]+ +- +[0-9]+/)) {
          seg = substr(line, RSTART, RLENGTH)
          gsub(/ /, "", seg)
          line = substr(line, 1, RSTART - 1) seg substr(line, RSTART + RLENGTH)
        }
        n = split(line, toks, /[ (`|,";]/)
        last = ""
        for (i = 1; i <= n; i++) {
          t = toks[i]
          sub(/[.)`;,:*\]]+$/, "", t)
          if (match(t, /\.[A-Za-z_][A-Za-z0-9_]*:[0-9]+(-[0-9]+)?$/)) {
            c = index(t, ":")
            nm = substr(t, 1, c - 1)
            rng = substr(t, c + 1)
            e = nm; sub(/^.*\./, "", e)
            if (judgeable(nm, e) || index(nm, "/") > 0) {
              # A path-shaped name on an extension outside the whitelists
              # (rst, ini, css, ...): let it flow into the resolution - a
              # tracked repo file of that name is judged by length, and a name
              # nothing carries is reported UNGUARDED, as the header promises.
              # (Round 22: it was dropped here, silently.) Bare exotic names
              # (no slash) stay dropped: indistinguishable from an option-path
              # tail (`fstab.text:91`); write such a citation with a path.
              print SRC " " NR " " nm " " rng
              last = nm
            }
            continue
          }
          if (match(t, /^:[0-9]+(-[0-9]+)?$/) && last != "") {
            print SRC " " NR " " last " " substr(t, 2)
            continue
          }
          if (match(t, /\.[A-Za-z0-9_]+$/)) {
            # Only a real file name can be the target of a bare ":NNN" on this line. A
            # dotted Nix option path (`networking.firewall.`) or a camelCase identifier
            # sets no target, so a port number following it is not read as a citation.
            e2 = t; sub(/^.*\./, "", e2)
            if (e2 ~ /^(nix|md|sh|pl|rs|json|py|c|txt|mount|service|socket|target|timer|automount|gz|log)$/) last = t
          }
        }
      }
    ' "$src"
  done
)

# 2. every reading a citation can denote. Repo files come from git's index, never from
#    a `find` over the working tree: gitignored checkouts (`.opencode/node_modules` and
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
      # a path inside a pin. Matching it by basename too would let a citation of a repo
      # path pass because some unrelated file of the same basename, elsewhere in the
      # tree, is long enough - the exact defect this check exists to catch.
      esc_name=$(printf '%s' "$name" | sed 's/[.[\*^$]/\\&/g')
      printf '%s\n' "$tracked" | grep -x -e "$esc_name" -e "./$esc_name" 2>/dev/null || true
      # Pinned sources are addressed by their path inside the source tree, so the name
      # has to match a path's tail exactly (`services/databases/postgresql.nix` is
      # <nixpkgs>/nixos/modules/services/databases/postgresql.nix). Tail-exact, not
      # basename-exact: the full relative path must line up.
      if [ -n "$pin_index" ]; then
        esc=$(printf '%s' "$name" | sed 's/[.[\*^$]/\\&/g')
        # `.*/-${esc}` is the store-component form: a name that starts with the
        # pin's own name (`switch-to-configuration-ng/src/main.rs`) resolves
        # against the pin's store directory `<hash>-<name>` - the bare tail needs
        # a `/` before the name, but the store component carries a `-`.
        printf '%s\n' "$pin_index" | grep -x -e "$pin/$name" -e ".*/$esc" -e ".*/-${esc}" 2>/dev/null || true
      fi
      ;;
    *)
      # A bare basename legitimately denotes several files (the repo's `btrfs.nix` and
      # the pinned nixpkgs `tasks/filesystems/btrfs.nix`); the caller accepts a pass if
      # any reading has the lines.
      esc_name=$(printf '%s' "$name" | sed 's/[.[\*^$]/\\&/g')
      esc_base=$(printf '%s' "$base" | sed 's/[.[\*^$]/\\&/g')
      printf '%s\n' "$tracked" | grep -x -e "$esc_name" -e "./$esc_name" -e ".*/$esc_base" 2>/dev/null || true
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
  if [ "$start" -gt "$end" ]; then
    printf 'OFF  site %s:%s cites %s:%s - a reversed range (start > end) denotes nothing\n' \
      "$site" "$line" "$name" "$range" >> "$off_file"
    continue
  fi
  targets=$(candidates_for "$name" "$site" | sort -u)
  if [ -z "$targets" ]; then
    top=$(printf "%s" "$name" | sed -n "s|^\([^/]*\)/.*$|\1|p")
    tail2=$(printf '%s' "$name" | awk -F/ '{if (NF >= 2) print $(NF-1) "/" $NF}')
    # Offence when the name claims a repo file: its first component is a directory of
    # this repo; or a two-component name whose basename is tracked (a prefix typo, a
    # `role/` for `roles/`); or its last two components are themselves a tracked repo
    # path (a repo file with junk in front of it). Deeper names that match nothing in
    # the repo are somebody else's tree, and are reported, not failed.
    if { [ -n "$top" ] && printf "%s\n" "$repo_top" | grep -qx "$top"; } ||
       { [ "$(printf '%s' "$name" | awk -F/ '{print NF}')" = 2 ] && printf '%s\n' "$tracked" | grep -qx ".*/$base"; } ||
       { [ -n "$tail2" ] && printf '%s\n' "$tracked" | grep -qx "$tail2"; }; then
      printf 'OFF  site %s:%s cites %s:%s - claims a file of this repo (%s), which git does not track\n' \
        "$site" "$line" "$name" "$range" "${top:+$top/}" >> "$off_file"
    else
      printf 'UNGUARDED  site %s:%s cites %s:%s - the name resolves to no file this check can read\n' \
        "$site" "$line" "$name" "$range" >> "$ungr_file"
    fi
    continue
  fi
  ok=0
  while IFS= read -r file; do
    [ -f "$file" ] || continue
    # awk, not wc -l: a file whose last line has no newline is one line, and `wc -l`
    # counts newlines (a citation to that last line read as past the end).
    last=$(awk 'END { print NR }' "$file")
    if [ "$start" -ge 1 ] && [ "$end" -le "$last" ]; then ok=1; break; fi
  done <<EOF
$targets
EOF
  [ "$ok" = 1 ] && continue
  printf 'OFF  site %s:%s cites %s:%s - no reading of that name has those lines (readings: %s)\n' \
    "$site" "$line" "$name" "$range" "$(printf '%s' "$targets" | tr '\n' ' ')" >> "$off_file"
done

n_tot=$(printf '%s\n' "$candidates" | grep -c . || true)
if [ "$n_tot" = 0 ]; then
  printf 'citation-check: the scan set is non-empty but produced no citations - with a sparse checkout every file read is skipped, and a check that judges nothing is not a pass.\n' >&2
  exit 2
fi
[ -s "$off_file" ] && cat "$off_file"
[ -s "$ungr_file" ] && cat "$ungr_file"
n_off=$( [ -s "$off_file" ] && grep -c . "$off_file" || echo 0)
n_ungr=$( [ -s "$ungr_file" ] && grep -c . "$ungr_file" || echo 0)

if [ "$n_tot" -gt 0 ] && [ $((n_ungr * 100 / n_tot)) -gt 20 ]; then
  printf 'citation-check: %s of %s candidates (%s%%) are unguarded; a green run that cannot judge most of its citations is not a pass - a pin is likely resolving to the wrong tree.\n' "$n_ungr" "$n_tot" "$((n_ungr * 100 / n_tot))" >&2
  exit 2
fi

printf 'citation-check: %s citations checked in %s scanned files, %s offenders, %s unguarded (names no readable file backs); pins: nixpkgs=%s stc=%s agenix=%s\n' \
  "$n_tot" "$n_files" "$n_off" "$n_ungr" "$pin" "$stc" "$agenix"
[ "$n_off" = 0 ] || exit 1
exit 0
