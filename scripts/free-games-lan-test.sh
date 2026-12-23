#!/usr/bin/env bash
# scripts/free-games-lan-test.sh
# Live check of the LAN path for the free strategy games (games/free-games.nix).
# Run it on the machine that JOINS, while the other machine HOSTS a game.
#
# Evidence comes from the running system, not from the module:
#   - `nft list ruleset` is what the firewall really contains, and the game
#     rules carry `counter`, so their packet counts are readable;
#   - `ss -lunp` / `ss -ltnp` show the port a game really binds.
# The ports below are documented listen ports, each with its source. Do not copy
# a port list out of games/free-games.nix: a copy only confirms the module's own
# numbers and can never find a wrong one.
#
# Documented ports, with the side that needs them inbound and the scope:
#   20595/udp  0 A.D.        HOST, LAN+tailnet - vendored manual, tag A26
#                              (binaries/data/mods/public/gui/manual/intro.txt:23)
#    1234/tcp  OpenRA        HOST, LAN+tailnet - Settings.cs:51 ListenPort at
#                              release-20250330; the join is TCP (Connection.cs)
#    2100/tcp  Warzone 2100  HOST, LAN+tailnet - GAMESERVERPORT 2100;
#                              DedicatedHost.md:20,46; join is by address
#    5556/tcp  FreeCiv       HOST, LAN+tailnet - man6/freeciv-server.6 default
#   15000/tcp  Wesnoth       HOST, LAN+tailnet - man wesnothd.6 at tag 1.18.7
#   35891/udp  OpenRA LAN    HOST, LAN ONLY - BeaconLib DiscoveryPort
#                              (Beacon.cs:19,30); the probe goes to
#                              IPAddress.Broadcast (Probe.cs:106), so it never
#                              arrives over Tailscale
#   35891 sport OpenRA LAN   JOINER, LAN ONLY, bounded to the ephemeral
#                              destination range - the answer is unicast from
#                              the host's 35891 to Probe.cs:40's socket
#                              (IPAddress.Any, port 0), so it is a NEW conntrack
#                              entry, not established
#    4555/udp  FreeCiv LAN   HOST, LAN ONLY - sernet.h:24 SERVER_LAN_PORT; bind
#                              at sernet.c:1324, group join at sernet.c:1348
#    4556/udp  FreeCiv LAN   JOINER, LAN ONLY - sernet.c:1582,1589 send the
#                              answer to group 225.1.1.1 at SERVER_LAN_PORT + 1;
#                              the client binds 4556 (servers.c:453,459,506)
set -u

HOST="${1:-}"

TCP_DOC=("1234" "2100" "5556" "15000")
UDP_DOC=("20595" "35891" "4555" "4556")
SPORT_DOC=("35891")

# The rules lib/privateNetRules and lib/privateNetSportRules generate read
#   ip saddr { ... } tcp dport { 1234, 2100, ... } counter accept
#   ip saddr { ... } udp sport { 35891 } udp dport { 32768-60999 } counter accept
# so the port pattern must match the `{ ... }` set form. The verdict is matched
# separately, at end of line: `[^}]*` cannot cross the closing brace, and the
# tor rules (`tcp dport { 9050, 9051, 9150 } reject with tcp reset`) contain
# `tcp dport` too - a reject rule reported as "the rule is there" reads as open.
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

echo "== 2. Game rules in force on THIS machine, with packet counts =="
if command -v nft >/dev/null 2>&1; then
  RULES="$(nft list ruleset 2>/dev/null)"
  echo "  tcp dport (host side, LAN + tailnet):"
  printf '%s\n' "$RULES" | grep -E 'tcp dport' | grep -E "$PORTS_TCP" | grep -E "$VERDICT" | sed 's/^/    /'
  echo "  udp dport (0 A.D. host side + LAN discovery):"
  printf '%s\n' "$RULES" | grep -E 'udp dport' | grep -E "$PORTS_UDP" | grep -E "$VERDICT" | sed 's/^/    /'
  echo "  udp sport (joiner-side discovery answer, bounded to the ephemeral range):"
  printf '%s\n' "$RULES" | grep -E 'udp sport' | grep -E "$PORTS_SPORT" | grep -E "$VERDICT" | sed 's/^/    /'
  echo "  Read it as: a documented port with no line under it = that path is
  blocked here, so add the port (host side) or the sport rule (joiner side) in
  games/free-games.nix. A line for a port no game documents is excess: drop it.
  A sport rule with NO 'udp dport' bound is a firewall-wide hole: fix it."
else
  echo "  nft not found; skipped"
fi

echo "== 3. What the games really bind - run this on the HOSTING machine =="
echo "  With the game running, as the playing user:"
echo "    ss -lunp | grep -E '$PROCS'"
echo "    ss -ltnp | grep -E '$PROCS'"
echo "  Expect: 0 A.D. UDP :20595; OpenRA TCP :1234 AND UDP :35891 (BeaconLib);"
echo "  Warzone TCP :2100; FreeCiv TCP :5556 plus UDP :4555; Wesnoth TCP :15000"
echo "  (a hosted game starts wesnothd itself). A bound port that section 2 does"
echo "  not list as accepted is the gap to fix in the module."

echo "== 4. UDP, settled by counters, sockets and conntrack =="
# The game rules carry `counter`, so the counts are the evidence: host a game,
# then on the host read the rule's packet count and on the joiner read the sport
# rule's count. A rule whose counter stays at 0 carried nothing.
echo "  Host side, listener:"
echo "    ss -lunp | grep -E '$PROCS'"
echo "  Rule counters (this machine, after a join attempt):"
echo "    sudo nft list ruleset | grep -E 'counter packets' | grep -E '20595|35891|4555|4556|1234|2100|5556|15000'"
echo "  Conntrack, joiner side:"
echo "    sudo conntrack -L -p udp 2>/dev/null | grep -E '20595|35891|4555|4556'"
echo "  Dropped packets are silent by default: networking.firewall.logRefusedPackets"
echo "  defaults to false. To see a discovery drop, set it true (with"
echo "  logRefusedUnicastsOnly = false) and read the journal."

echo "== 5. Join path per game =="
# Discovery is LAN-only (broadcast / TTL-1 multicast never route), so over
# Tailscale every game is joined by address: use the host's 100.64.0.0/10
# address or its MagicDNS name (a .local name is mDNS and does not work there).
echo "  0 A.D.: one player picks Host Game, the other picks Join game and types"
echo "    that host's address (the WFG lobby is internet-only; there is no LAN"
echo "    announce). Host needs UDP 20595 open."
echo "  OpenRA: the LAN list needs 35891 both ways (probe out, answer in);"
echo "    Direct Connect on TCP 1234 is the full path and needs no discovery rule"
echo "  Warzone 2100: join by address, TCP 2100 (the public lobby is outbound"
echo "    HTTPS and is not needed for a LAN-only game)"
echo "  FreeCiv: the LAN server list needs 4555 (host) and 4556 (joiner) and it"
echo "    is UNAUTHENTICATED - a LAN-adjacent device can inject rows into it, so"
echo "    the safe path, and the one to teach the kids, is Connect to Server +"
echo "    5556"
echo "  Wesnoth: Multiplayer -> Connect to Server, address + 15000 (nothing"
echo "    announces a client-hosted game to the LAN in the pinned build)"
