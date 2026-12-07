# A curated flat corpus of system fonts for the ArtCraft "Crafting Apps"
# (packages/craft-apps). Why this exists is documented where the apps are
# packaged (packages/craft-apps/default.nix, "Font discovery"): the apps'
# document-font catalog is craft-font-catalog's bounded scan — a 64 MiB
# listed-bytes budget shared by at most 16 roots, walked LIFO (the LAST roots
# first), skipping symlinks and collections. On this machine the default
# roots start at /usr/share/fonts, a multi-gigabyte tree whose first entries
# burn the whole budget before Liberation, DejaVu or the user's own faces are
# ever reached — so PdfCraft's font picker ends up with its three built-in
# faces plus a handful of stragglers.
#
# This module builds one flat directory (~/.local/share/craft-fonts-corpus/
# fonts) of real font files, a few hundred of the most useful faces: the
# user's own fonts first (Ioskeley Mono, Inter, CommitMono, the book fonts),
# the household's chosen faces (Aptos, IBM Plex), then the standard document
# families (Liberation, DejaVu, Noto core, metric-compatible Carlito/Caladea/
# Croscore, STIX, the Microsoft core faces, ...). The corpus stays under the
# scan budget by construction, and the app wrappers prepend its parent to
# XDG_DATA_DIRS, which lands it in the first 16 scan roots near the LIFO
# front, so the catalog lists the whole corpus in every app on every host
# (CachyOS and the NixOS hosts).
#
# The builder runs at every home-manager activation. It is idempotent and
# cheap: one find(1) pass over the source trees, a priority sort, then
# hardlink-or-CoW-copy of ~56 MiB and an atomic directory swap. Font files
# are only ever read and linked/copied, never modified. The first copy of a
# file name wins, which collapses one family installed in several trees.
{ lib, pkgs, ... }:

let
  # Whole-corpus cap, comfortably below the apps' 64 MiB scan budget so the
  # corpus always lists in full. (The scan also rejects single files above
  # 16 MiB; the builder applies the same limit.)
  corpusCapBytes = 56 * 1024 * 1024;
  # Cap for the user's-own-fonts patterns: the book faces plus a few
  # Ioskeley Mono builds. Sized against the corpus cap so the standard
  # families below always keep their share.
  userCapBytes = 22 * 1024 * 1024;

  # Basename globs, case-insensitive, matched against the FILE NAME (not the
  # path). The scan walks the list in order: every file matching pattern N is
  # offered before any file matching pattern N+1; within one pattern, smaller
  # files first. The order below IS the fill policy. Extensions are limited
  # to .ttf/.otf by the finder (the apps' scan rejects .ttc collections, so
  # the corpus never copies them).
  #
  # The user tier leads with the book faces (Charis, Inconsolata, STIX Two
  # Math, Libre Baskerville) and ends with Ioskeley Mono on purpose: the
  # tier's cap cannot hold everything, the book faces are the ones document
  # apps actually need, and at equal priority the multi-megabyte Ioskeley
  # Nerd Font builds would otherwise outrank them on size.
  userPatterns = [
    "Charis*"
    # The book build only: the plain "Inconsolata*" glob also matches the
    # multi-megabyte Nerd Font builds in the ~/.local/share/fonts drop dir,
    # which would eat the whole tier before the faces below are reached.
    "Inconsolatazi4*"
    "STIXTwoMath*"
    "LibreBaskerville*"
    "CommitMono*"
    "Inter-*"
    "InterVariable*"
    "IoskeleyMono*"
  ];
  systemPatterns = [
    "Aptos*"
    "IBMPlex*"
    "IBM_Plex*"
    "Liberation*"
    "DejaVu*"
    # Noto core as the classic four styles per family, then the symbol and
    # math companions: "NotoSans-*" alone would pull every weight (Light,
    # Medium, Thin, Black) of the multi-megabyte families and starve the
    # rest of the list.
    "NotoSans-Regular*"
    "NotoSans-Bold*"
    "NotoSans-Italic*"
    "NotoSans-BoldItalic*"
    "NotoSerif-Regular*"
    "NotoSerif-Bold*"
    "NotoSerif-Italic*"
    "NotoSerif-BoldItalic*"
    "NotoSansMono-Regular*"
    "NotoSansMono-Bold*"
    "NotoSansMono-Italic*"
    "NotoSansMono-BoldItalic*"
    "NotoSansSymbols*"
    "NotoSansMath*"
    "NotoMusic-*"
    "Carlito*"
    "Caladea*"
    "Arimo*"
    "Cousine*"
    "Tinos*"
    "STIXTwo*"
    "Nimbus*"
    "FreeSans*"
    "FreeSerif*"
    "FreeMono*"
    "calibri*"
    "cambria*"
    "candara*"
    "consola*"
    "constan*"
    "corbel*"
    "Roboto-*"
    "RobotoCondensed-*"
    "OpenSans*"
    "SourceSans*"
    "SourceSerif*"
    "SourceCode*"
    "FiraCode*"
    "FiraSans-*"
    "Hack*"
    "DroidSans-*"
    "DroidSerif*"
    "DroidSansMono*"
    "LinLibertine*"
    "LinBiolinum*"
    "Ubuntu*"
    "JetBrainsMono*"
    "Iosevka*"
    "Meslo*"
    "Adwaita*"
    # Popular families on other hosts (no-ops where absent).
    "Lato*"
    "Montserrat*"
    "Oswald*"
    "Merriweather*"
  ];
  userCount = builtins.length userPatterns;
  patterns = userPatterns ++ systemPatterns;

  # Source trees, any of which may hold any pattern. ~/.nix-profile/share/
  # fonts carries the home-manager fonts (Ioskeley Mono on CachyOS);
  # /run/current-system/sw is the NixOS system profile (absent on CachyOS,
  # skipped). /usr/local precedes /usr/share: host-local admin fonts outrank
  # the distro's.
  sourceDirs = [
    "$HOME/.local/share/fonts"
    "$HOME/.nix-profile/share/fonts"
    "/usr/local/share/fonts"
    "/run/current-system/sw/share/X11/fonts"
    "/run/current-system/sw/share/fonts"
    "/usr/share/fonts"
  ];

  inherit (lib) escapeShellArg;
  find = "${pkgs.findutils}/bin/find";
  sort = "${pkgs.coreutils}/bin/sort";
  cp = "${pkgs.coreutils}/bin/cp";
  rm = "${pkgs.coreutils}/bin/rm";
  mv = "${pkgs.coreutils}/bin/mv";
  mkdir = "${pkgs.coreutils}/bin/mkdir";
  basename = "${pkgs.coreutils}/bin/basename";
in
{
  home.activation.craftFontsCorpus = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    set -u
    corpus="$HOME/.local/share/craft-fonts-corpus"
    new="$corpus/.new"
    userCap=${toString userCapBytes}
    corpusCap=${toString corpusCapBytes}
    userCount=${toString userCount}
    patterns=(
      ${lib.concatStringsSep "\n      " (map escapeShellArg patterns)}
    )

    used=0
    userUsed=0
    declare -A seen

    # take SIZE FILE PRIORITY: link or copy into the staging dir while under
    # the caps. User-tier patterns are bounded by userCap on top of the
    # corpus-wide cap; everything else only by the corpus cap. Duplicate
    # basenames are skipped (first offer wins — the priority sort already
    # ordered the offers).
    take() {
      local sz=$1 f=$2 pri=$3 base
      [ "$sz" -le 16777216 ] || return 0
      base=$(${basename} -- "$f")
      [ -n "''${seen[$base]:-}" ] && return 0
      if [ $((used + sz)) -gt "$corpusCap" ]; then return 0; fi
      if [ "$pri" -lt "$userCount" ] && [ $((userUsed + sz)) -gt "$userCap" ]; then return 0; fi
      $DRY_RUN_CMD ${cp} -L --reflink=auto -- "$f" "$new/$base" 2>/dev/null || return 0
      seen[$base]=1
      used=$((used + sz))
      if [ "$pri" -lt "$userCount" ]; then userUsed=$((userUsed + sz)); fi
    }

    # list_tree DIR: every .ttf/.otf below DIR (links followed, so nix-store
    # symlinks resolve) as TAB rows "PRIORITY SIZE PATH", PRIORITY being the
    # index of the first matching pattern (999 = no match, filtered below).
    # Grouping into one row stream per tree keeps the find(1) count at one
    # per source; the priority sort afterwards imposes the fill order.
    list_tree() {
      local d=$1 f b sz pri i
      [ -d "$d" ] || return 0
      while IFS=$'\t' read -r sz f; do
        b=$(${basename} -- "$f")
        pri=999
        for i in "''${!patterns[@]}"; do
          case $b in
            ''${patterns[$i]}) pri=$i; break ;;
          esac
        done
        [ "$pri" -eq 999 ] && continue
        printf '%s\t%s\t%s\n' "$pri" "$sz" "$f"
      done < <(${find} -L "$d" -maxdepth 8 -type f \( -iname '*.ttf' -o -iname '*.otf' \) -printf '%s\t%p\n' 2>/dev/null)
    }

    $DRY_RUN_CMD ${rm} -rf "$new"
    $DRY_RUN_CMD ${mkdir} -p "$new"

    # Fill the staging dir in priority order (process substitution, not a
    # pipe: the loop must run in this shell so the accounting survives).
    while IFS=$'\t' read -r pri sz f; do
      take "$sz" "$f" "$pri"
    done < <(
      {
        ${lib.concatStringsSep "\n        " (map (d: "list_tree ${escapeShellArg d}") sourceDirs)}
      } | ${sort} -t "$(printf '\t')" -k1,1n -k3,3
    )

    if [ -d "$corpus/fonts" ]; then
      $DRY_RUN_CMD ${rm} -rf "$corpus/fonts.prev"
      $DRY_RUN_CMD ${mv} -T "$corpus/fonts" "$corpus/fonts.prev"
    fi
    $DRY_RUN_CMD ${mv} -T "$new" "$corpus/fonts"
    $DRY_RUN_CMD ${rm} -rf "$corpus/fonts.prev"
    echo "craft-fonts corpus: $((used / 1024)) KiB, ''${#seen[@]} faces" >&2
  '';
}
