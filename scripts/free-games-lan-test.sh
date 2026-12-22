#!/usr/bin/env bash
# LAN multiplayer reachability test for the free game set (games/free-games.nix).
#
# Run it on the machine that JOINS, passing the host player's address (LAN
# address, or the peer's Tailscale address). It answers three questions that a
# config review cannot:
#   1. are the game packages installed and on PATH on this machine,
#   2. does the running ruleset carry the module's scoped accept rules,
#   3. is the hosting machine's listen port reachable from here.
#
# TCP probes use bash's /dev/tcp, so they need no extra package. UDP probes
# need a listener, so the UDP rows are settled by hosting a real lobby and
# watching the nft counters (last section).
#
# Port list kept in sync with games/free-games.nix (lanHostPorts).

set -eu

TCP_PORTS=("8088" "15000" "21220" "24000")
UDP_PORTS=("8088" "10500" "12321" "15000" "21220")
# Binary names, each verified: openra-{ra,cnc,d2k}, openra-ra-server,
# freeciv-gtk3.22, freeciv-server, freeciv-mp-gtk3, wesnoth, wesnothd from the
# built outputs of this pin; 0ad and warzone2100 from their package sources
# (zeroad-unwrapped installs bin/0ad; warzone2100 meta.mainProgram).
GAMES=("0ad" "openra-ra" "openra-cnc" "openra-d2k" "openra-ra-server" "warzone2100" "freeciv-gtk3.22" "freeciv-server" "freeciv-mp-gtk3" "wesnoth" "wesnothd")

host="${1:-}"

echo "== 1. installed game binaries on this machine =="
found=0
for g in "${GAMES[@]}"; do
  if command -v "$g" >/dev/null 2>&1; then
    printf '  present  %s -> %s\n' "$g" "$(command -v "$g")"
    found=$((found + 1))
  fi
done
[ "$found" -gt 0 ] || echo "  none of ${GAMES[*]} is on PATH: roles.free-games.enable is off, or the profile is stale"

if [ -z "$host" ]; then
  echo
  echo "== 2. firewall rules on this machine (needs root) =="
  echo "  run: sudo nft list ruleset | grep -E 'dport (8088|10500|12321|15000|21220|24000)'"
  echo
  echo "usage: $0 <address-of-the-hosting-player>   # then section 3 runs"
  exit 0
fi

echo
echo "== 2. TCP probes to the hosting machine $host =="
for p in "${TCP_PORTS[@]}"; do
  if timeout 3 bash -c "exec 3<>/dev/tcp/$host/$p" 2>/dev/null; then
    echo "  OPEN     tcp/$p   (a listener is up, the rule let the SYN through)"
    exec 3<&- 3>&- || true
  else
    echo "  closed   tcp/$p   (no listener running, or the rule is missing - start the game's lobby on $host and re-run)"
  fi
done

echo
echo "== 3. UDP: host a real lobby, then read the counters =="
echo "  on $host: start the game and create a LAN game (0 A.D./OpenRA/Warzone lobby)."
echo "  here:     join it. Then on $host run:"
echo "            sudo nft list ruleset | grep -E 'dport (8088|10500|12321|15000|21220)' -A2"
echo "  a rule whose packet counter grows during the match is the port in use;"
echo "  a port that never counts is unused - drop it from games/free-games.nix."
