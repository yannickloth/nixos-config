# The LAN rules games/free-games.nix generates, read from a host that enables
# it. Sourced from the config, not restated here: change a port, a source range
# or the ephemeral bound in the module and this snapshot goes red, which is the
# point (the rule-steam snapshot restates its ports; this one does not, so the
# module is the only source of the port list). It mirrors the module's three rule
# groups - game traffic from lanSourceRanges with an ip6 half, LAN discovery
# from lanSubnetRanges IPv4-only, and the joiner-side discovery answer bounded to
# the ephemeral destination range.
#
# It is a change detector, not a port-correctness check: a wrong port number
# stays green here. Live proof is scripts/free-games-lan-test.sh on the hosts.
{ flake }:
with (import ../../../lib);
let
  cfg = flake.nixosConfigurations.desktop-leto.config.roles.free-games;
  v4Source = builtins.concatStringsSep ", " cfg.lanSourceRanges;
  v4Lan = builtins.concatStringsSep ", " cfg.lanSubnetRanges;
in
builtins.concatStringsSep "\n" (
  builtins.filter (s: s != "") [
    (privateNetRules {
      tcp = cfg.lanHostPorts.tcp;
      udp = cfg.lanHostPorts.udp;
      v4 = v4Source;
      counter = true;
    })
    (privateNetRules {
      udp = cfg.lanDiscoveryPorts.udp;
      v4 = v4Lan;
      v6 = false;
      counter = true;
    })
    (privateNetSportRules {
      udp = cfg.lanReplySports.udp;
      dport = cfg.lanReplyDestPorts;
      v4 = v4Lan;
      counter = true;
    })
  ]
)
