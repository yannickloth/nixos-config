#!/usr/bin/env bash
# scripts/free-games-lan-test.sh
# Live check of the LAN hosting path for the free strategy games
# (games/free-games.nix). Run it on the machine that JOINS, while the other
# machine HOSTS a game.
#
# Evidence comes from the running system, not from the module:
#   - `nft list ruleset` is what the firewall really contains;
#   - `ss -lunp` / `ss -ltnp` show the port a game really binds.
# The ports below are documented listen ports, each with its source. Do not
# copy a port list out of games/free-games.nix: a copy only confirms the
# module's own numbers and can never find a wrong one.
#
# Documented ports, with the side that needs them inbound:
#   20595/udp  0 A.D.        HOST - vendored manual, tag A26
#                              (binaries/data/mods/public/gui/manual/intro.txt:23)
#    1234/tcp  OpenRA        HOST - Settings.cs ListenPort at release-20250330
#   35891/udp  OpenRA LAN    HOST - BeaconLib DiscoveryPort (Beacon.cs:19); the
#                              joiner broadcasts a probe here (Probe.cs:106)
#   35891 sport OpenRA LAN   JOINER - the answer is unicast from the host's
#                              35891 to an ephemeral client port, so it is not
#                              an established reply: it needs `udp sport 35891`
#    2100/tcp  Warzone 2100  HOST - doc/hosting/DedicatedHost.md --gameport
#    5556/tcp  FreeCiv       HOST - man6/freeciv-server.6 default
#    4555/udp  FreeCiv LAN   HOST - sernet.h SERVER_LAN_PORT at R3_2_6, the
#                              announce socket the host binds
#    4556/udp  FreeCiv LAN   JOINER - sernet.c:1582,1589 send the answer to the
#                              multicast group at SERVER_LAN_PORT + 1
#   15000/tcp  Wesnoth       HOST - man wesnothd.6 at tag 1.18.7 default
set -u

HOST="${1:-}"

TCP_DOC=("1234" "2100" "5556" "15000")
UDP_DOC=("20595" "35891" "4555" "4556")
SPORT_DOC=("35891")

# The rules lib/privateNetRules generates read
#   ip saddr { ... } tcp dport { 1234, 2100, 5556, 15000 } accept
# so the port pattern must match the `{ ... }` set form as well as a bare
# `dport 1234`. Matching the verdict inside the same expression cannot work -
# `[^}]*` stops at the closing brace - so the verdict is checked separately, at
# the end of the line. It must be checked: the tor block rules contain
# `tcp dport { 9050, 9051, 9150 } reject with tcp reset`, and a reject rule
# reported as "the rule is there" reads as open.
PORTS_TCP='dport [^}]*\b(1234|2100|5556|15000)\b'
PORTS_UDP='dport [^}]*\b(20595|35891|4555|4556)\b'
PORTS_SPORT='sport [^}]*\b35891\b'
VERDICT='accept[[:space:]]*$'

# Binary names, each verified: openra-{ra,cnc,d2k}, openra-{ra,cnc,d2k}-server,
# freeciv-gtk3.22, freeciv-server, freeciv-mp-gtk3, wesnoth, wesnothd from the
# built outputs of this pin; 0ad and warzone2100 from their package sources
# (zeroad-unwrapped installs bin/0ad; warzone2100 meta.mainProgram).
PROCS='0ad|pyrogenesis|openra|warzone2100|freeciv|wesnoth'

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

echo "== 2. Game-port rules in force on THIS machine (accept rules only) =="
if command -v nft >/dev/null 2>&1; then
  RULES="$(nft list ruleset 2>/dev/null)"
  echo "  tcp dport:"
  printf '%s\n' "$RULES" | grep -E 'tcp dport' | grep -E "$PORTS_TCP" | grep -E "$VERDICT" | sed 's/^/    /'
  echo "  udp dport:"
  printf '%s\n' "$RULES" | grep -E 'udp dport' | grep -E "$PORTS_UDP" | grep -E "$VERDICT" | sed 's/^/    /'
  echo "  udp sport (joiner-side discovery answers):"
  printf '%s\n' "$RULES" | grep -E 'udp sport' | grep -E "$PORTS_SPORT" | grep -E "$VERDICT" | sed 's/^/    /'
  echo "  Read it as: a documented port with no line under it = that path is
  blocked here, so add the port (host side) or the sport rule (joiner side) in
  games/free-games.nix. A line for a port no game documents is excess: drop it."
else
  echo "  nft not found; skipped"
fi

echo "== 3. What the games really bind - run this on the HOSTING machine =="
echo "  With the game running, as the playing user:"
echo "    ss -lunp | grep -E '$PROCS'"
echo "    ss -ltnp | grep -E '$PROCS'"
echo "  Expect: 0 A.D. UDP :20595; OpenRA TCP :1234 AND UDP :35891 (BeaconLib);"
echo "  Warzone TCP :2100; FreeCiv TCP :5556 plus UDP :4555; Wesnoth TCP :15000."
echo "  A bound port that section 2 does not list as accepted on the joiner is"
echo "  the gap to fix in the module."

echo "== 4. UDP, settled by sockets and conntrack =="
# privateNetRules/privateNetSportRules emit no `counter` keyword, so
# `nft list ruleset` shows no per-rule counters - packet counting is not
# available for these rules.
echo "  Host side: the ss -lunp line above is the listener."
echo "  Joiner side, after a join:"
echo "    sudo conntrack -L -p udp 2>/dev/null | grep -E '20595|35891|4555|4556'"
echo "  An entry with the host's address as source proves the inbound rule"
echo "  carried the traffic. For the OpenRA LAN list, watch the answer arrive:"
echo "    sudo conntrack -L -p udp 2>/dev/null | grep 35891"
echo "  No entry and an empty LAN list = the sport rule is missing. To watch"
echo "  packets instead, run: sudo nft monitor trace"

echo "== 5. Join path per game =="
echo "  0 A.D.: one player picks Host Game, the other types that host's address"
echo "  OpenRA: the LAN list needs UDP 35891 both ways (probe out, answer in);"
echo "    Direct Connect on TCP 1234 works with no discovery rule"
echo "  Warzone 2100: Network -> Multiplayer, join by address, TCP 2100"
echo "  FreeCiv: the LAN list needs UDP 4555 (host) and 4556 (joiner); otherwise"
echo "    Connect to Server, address + 5556"
echo "  Wesnoth: Multiplayer -> Direct Connect, address + 15000 (a client-hosted"
echo "    game publishes nothing to the LAN in the pinned build)"
