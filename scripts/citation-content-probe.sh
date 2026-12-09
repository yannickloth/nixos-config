#!/bin/sh
# Review aid for the citation gate: print the lines a citation names, so a
# human can judge MEANING (the gate itself checks length only - see
# scripts/citation-check.sh's header). usage:
#   sh scripts/citation-content-probe.sh file:LINE[-END] [file:LINE ...]
set -eu
[ $# -ge 1 ] || { echo "usage: $0 file:LINE[-END] [...]" >&2; exit 2; }
for spec in "$@"; do
  case $spec in
    *:*) ;;
    *) echo "$spec: expected file:LINE[-END]" >&2; exit 2 ;;
  esac
  file=${spec%:*}
  range=${spec##*:}
  start=${range%%-*}
  end=${range##*-}
  case $start in
    ''|*[!0-9]*) echo "$spec: line number expected" >&2; exit 2 ;;
  esac
  case $end in
    ''|*[!0-9]*) echo "$spec: line or end expected" >&2; exit 2 ;;
  esac
  [ -f "$file" ] || { echo "$spec: no such file: $file" >&2; exit 2; }
  echo "== $spec"
  sed -n "${start},${end}p" "$file"
done
