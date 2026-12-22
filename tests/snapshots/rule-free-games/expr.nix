# The LAN hosting rules games/free-games.nix generates, read from a host that
# enables it. Sourced from the config, not restated here: change a port in the
# module and this snapshot goes red, which is the point (the rule-steam
# snapshot restates its ports; this one does not, so the module is the only
# source of the port list).
{ flake }:
with (import ../../../lib);
privateNetRules {
  tcp = flake.nixosConfigurations.desktop-leto.config.roles.free-games.lanHostPorts.tcp;
  udp = flake.nixosConfigurations.desktop-leto.config.roles.free-games.lanHostPorts.udp;
}
