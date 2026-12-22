#!/usr/bin/env bash
# scripts/free-games-lan-test.sh
# Live check of the LAN hosting path for the free strategy games
# (games/free-games.nix). Run it on the machine that JOINS, while the other
# machine HOSTS a game.
#
# Evidence comes from the running system, not from the module:
#   - `nft list ruleset` is what the firewall really contains;
#   - `ss -lunp` / `ss -ltnp` show the port a game really binds.
# The ports below are the documented listen ports, each with its source. Do not
# copy a port list out of games/free-games.nix: a copy only confirms the
# module's own numbers and can never find a wrong one.
#
# Documented listen ports (same provenance as the module comment):
#   20595/udp  0 A.D.        vendored manual, tag A26 (gui/manual/intro.txt:23)
#    1234/tcp  OpenRA        Settings.cs ListenPort at release-20250330
#    2100/tcp  Warzone 2100  doc/hosting/DedicatedHost.md (--gameport default)
#    5556/tcp  FreeCiv       man6/freeciv-server.6 default
#    4555/udp  FreeCiv LAN   server/sernet.h SERVER_LAN_PORT at tag R3_2_6
#   15000/tcp  Wesnoth       man wesnothd.6 at tag 1.18.7
set -u

HOST="${1:-}"

TCP_DOC=("1234" "2100" "5556" "15000")
UDP_DOC=("20595" "4555" "4556")

# The rules lib/privateNetRules generates read
#   ip saddr { ... } tcp dport { 1234, 2100, 5556, 15000 } accept
# so the pattern must match the `{ ... }` set form as well as a bare
# `dport 1234`. `grep -E 'dport (1234|...)'` matches nothing - false negative.
TCP_RE='dport [^}]*\b(1234|2100|5556|15000)\b'
UDP_RE='dport [^}]*\b(20595|4555|4556)\b'

# Binary names, each verified: openra-{ra,cnc,d2k}, openra-ra-server,
# freeciv-gtk3.22, freeciv-server, freeciv-mp-gtk3, wesnoth, wesnothd from the
# built outputs of this pin; 0ad and warzone2100 from their package sources
# (zeroad-unwrapped installs bin/0ad; warzone2100 meta.mainProgram).
PROCS='0ad|openra|pyrogenesis|warzone2100|freeciv|wesnoth'

if [ -z "$HOST" ]; then
  echo "usage: $0 <host-playing-ip>   (the address of the machine hosting the game)"
  exit 2
fi

echo "== 1. TCP reachability from this machine to $HOST =="
for p in "${TCP_DOC[@]}"; do
  if timeout 5 bash -c "exec 3<>/dev/tcp/$HOST/$p" 2>/dev/null; then
    echo "  $p/tcp OPEN"
  else
    echo "  $p/tcp closed or filtered (normal when nobody hosts that game)"
  fi
done

echo "== 2. Game-port input rules in force on THIS machine =="
if command -v nft >/dev/null 2>&1; then
  RULES="$(nft list ruleset 2>/dev/null)"
  for fam in tcp udp; do
    echo "  $fam:"
    if [ "$fam" = tcp ]; then RE="$TCP_RE"; else RE="$UDP_RE"; fi
    MATCH="$(printf '%s\n' "$RULES" | grep -E "$fam dport" | grep -E "$RE")"
    if [ -n "$MATCH" ]; then printf '%s\n' "$MATCH" | sed 's/^/    /'; else echo "    (none)"; fi
  done
  echo "  A documented port with (none) = the joiner cannot reach that host: add"
  echo "  it to lanGamePorts in games/free-games.nix. A rule for a port no game"
  echo "  documents is excess: drop that port."
else
  echo "  nft not found; skipped"
fi

echo "== 3. What the games really bind - run this on the HOSTING machine =="
echo "  With the game running, as the playing user:"
echo "    ss -lunp | grep -E '$PROCS'"
echo "    ss -ltnp | grep -E '$PROCS'"
echo "  Expect: 0 A.D. UDP :20595; OpenRA TCP :1234; Warzone TCP :2100;"
echo "  FreeCiv TCP :5556 plus UDP :4555; Wesnoth TCP :15000. A bound port that"
echo "  section 2 does not list on the joiner is the gap to fix in the module."

echo "== 4. UDP, settled by sockets and conntrack =="
# privateNetRules emits no `counter` keyword, so `nft list ruleset` shows no
# per-rule counters for these rules - packet counting is not available here.
echo "  Host side: the ss -lunp line above is the listener."
echo "  Joiner side, after a join:"
echo "    sudo conntrack -L -p udp 2>/dev/null | grep -E '20595|4555|4556'"
echo "  An entry with the host's address as source proves the inbound rule"
echo "  carried the traffic. No entry and a failed join = the rule is not doing"
echo "  its job. To watch packets arrive instead, run: sudo nft monitor trace"
echo "  while adding a temporary trace rule for the port."

echo "== 5. Join path per game (no discovery service is installed for these) =="
echo "  0 A.D.: one player picks Host Game, the other types that host's address"
echo "  OpenRA: the LAN list shows the host (TCP 1234); Direct Connect also works"
echo "  Warzone 2100: Network -> Multiplayer, join by address, TCP 2100"
echo "  FreeCiv: the LAN server list needs UDP 4555; otherwise Connect to Server,"
echo "    address + 5556"
echo "  Wesnoth: Multiplayer -> Direct Connect, address + 15000 (the pinned build"
echo "    has no avahi, so the auto-discovery list stays empty)"
