{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.services.plantuml-server;
in
{
  # ONE PlantUML server for the whole home network, imported by server-nike
  # alone (removed from environments/family-host.nix so the other family hosts
  # no longer each run their own JVM; desktop-leto's sat idle at ~476 MiB).
  # Clients use http://server-nike:10101/plantuml/ (Tailscale MagicDNS) or
  # http://192.168.178.25:10101/plantuml/ on the LAN.
  #
  # 0.0.0.0, not the module default 127.0.0.1: the network boundary is
  # server-nike's firewall, not a loopback bind. The module has no
  # openFirewall option; hosts/server-nike/server-nike.nix adds explicit tcp
  # 10101 accept rules for the tailnet (IPv4 100.64.0.0/10 and the Tailscale
  # IPv6 ULA fd7a:115c:a1e0::/48) and the local LAN (192.168.178.0/24), so
  # only tailnet + local access reach it (loopback is accepted by the firewall
  # by default). listenHost is defined at pinned nixpkgs
  # services/web-apps/plantuml-server.nix:70 and wired into jetty.http.host at
  # pinned nixpkgs services/web-apps/plantuml-server.nix:121.
  services.plantuml-server = {
    enable = true;
    listenHost = "0.0.0.0";
    listenPort = 10101;

    # The pinned module defaults to Jetty 11 (packages.jetty = jetty_11).
    # plantuml-server 1.2026.3 ships a Jakarta EE 11 WAR: its WEB-INF/web.xml
    # declares web-app 6.1 and servlet-class
    # org.eclipse.jetty.ee11.jsp.JettyJspServlet, which Jetty 11 does not
    # have. On Jetty 11 the PlantUML WebAppContext fails startup
    # ("Class loading error for holder jsp", UNAVAILABLE) and every request
    # under /plantuml/ answers 503 while the daemon still looks healthy.
    packages.jetty = pkgs.jetty_12;
  };

  # The module's fixed start command passes `--module=deploy,http,jsp` and
  # places the jetty.* properties after it; Jetty 12 has no plain `jsp`,
  # `deploy` or `http` module names matching that setup (the EE11 names are
  # ee11-deploy and ee11-jsp; http still exists) and ignores the properties
  # placed after --module (it falls back to 0.0.0.0:8080). Override the script
  # with the Jetty 12 invocation: properties first, then the EE11 modules.
  # Verified against the pinned plantuml-server 1.2026.3 WAR and jetty_12:
  # context AVAILABLE and a /plantuml/png/ request returns 200 image/png.
  systemd.services.plantuml-server.script = mkForce ''
    ${cfg.packages.jdk}/bin/java \
      -jar ${cfg.packages.jetty}/start.jar \
        jetty.home=${cfg.packages.jetty} \
        jetty.base=${cfg.package} \
        jetty.http.host=${cfg.listenHost} \
        jetty.http.port=${toString cfg.listenPort} \
        --module=ee11-deploy,http,ee11-jsp
  '';

  environment.systemPackages = with pkgs; [
    graphviz
  ];
}
