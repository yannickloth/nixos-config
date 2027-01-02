{ lib, ... }:

with lib;

{
  networking = {
    # nftables backend for the firewall. Requires that no iptables-based
    # `networking.firewall.extraCommands` remain: SONOS (services/sonos.nix)
    # was converted to a native nftables set and Samba's netbios-ns helper
    # (services/samba.nix) removed, so nftables now evaluates cleanly.
    nftables.enable = true;
    firewall = {
      enable = true;
      # No explicit port ranges here: KDE Connect (1714-1764 TCP/UDP) is
      # opened automatically by programs.kdeconnect.enable (enabled on all
      # laptops via apps/kdeconnect.nix), and mDNS discovery (UDP 5353) by
      # services.avahi.openFirewall. SONOS opens its own ports.
    };
    # nix-serve (port 5000) is reachable only from Tailscale peers (CGNAT
    # 100.64.0.0/10) so the laptops can share builds; not from LAN/internet.
    firewall.extraInputRules = ''
      tcp dport 5000 ip saddr 100.64.0.0/10 accept
      tcp dport 5000 ip6 saddr fd7a:115c:a1e0::/48 accept
      # OpenCode background service (users/opencode-serve.nix), nicky 49374
      # and aeiuno 49375: the listener binds 0.0.0.0, so this rule is the
      # only gate — tailnet peers (CGNAT + the fd7a ULA) only, like orca/6768
      # on server-nike. One line per port, mirroring the proven rules above.
      tcp dport 49374 ip saddr 100.64.0.0/10 accept
      tcp dport 49374 ip6 saddr fd7a:115c:a1e0::/48 accept
      tcp dport 49375 ip saddr 100.64.0.0/10 accept
      tcp dport 49375 ip6 saddr fd7a:115c:a1e0::/48 accept
    '';
  };
}
