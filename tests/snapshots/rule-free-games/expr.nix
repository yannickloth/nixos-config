# The LAN rules games/free-games.nix generates, read from a host that enables
# it. Sourced from the config, not restated here: change a port in the module
# and this snapshot goes red, which is the point (the rule-steam snapshot
# restates its ports; this one does not, so the module is the only source of
# the port list). It mirrors the module's extraInputRules composition - host-side
# dport rules plus the joiner-side discovery sport rules - so both halves are
# covered. It is a change detector, not a port-correctness check: a wrong port
# number stays green here, and is settled by scripts/free-games-lan-test.sh on
# the live hosts.
{ flake }:
with (import ../../../lib);
let
  cfg = flake.nixosConfigurations.desktop-leto.config.roles.free-games;
in
privateNetRules {
  tcp = cfg.lanHostPorts.tcp;
  udp = cfg.lanHostPorts.udp;
}
+ "\n"
+ privateNetSportRules {
  udp = cfg.lanReplySports.udp;
}
