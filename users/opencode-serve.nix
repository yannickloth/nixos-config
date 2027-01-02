# Boot-started OpenCode background service for the adult accounts (nicky,
# aeiuno), reachable over the tailnet without anyone logging in.
#
# OpenCode V2 runs one shared background service per user (`opencode serve
# --service` — the same process the TUI/web clients attach to; verified from
# /proc/<pid>/cmdline). This module runs that command as a systemd user unit
# under default.target, so a lingered user manager starts it at boot. Clients
# (TUI, web UI, opencode-desktop) resolve the server from
# ~/.config/opencode/service.json — which carries hostname, port AND the
# server-generated password — so the activation below merges hostname/port
# into that file while preserving opencode's own keys.
#
# Bind address: observed on 2.7.0 — the server binds exactly the address in
# service.json `hostname` (here the host's Tailscale IP), not a wildcard, so
# the listener itself is tailnet-only and loopback connections are refused.
# The nftables rules opening 49374/49375 to the tailnet ranges are a hard gate
# on top: they keep the port closed to LAN/public interfaces if the hostname
# is ever overridden to a wildcard, and they document the intent next to the
# other tailnet-only rules (environments/laptop-firewall.nix,
# hosts/server-nike). The web UI is password-protected on top of both.
#
# Clients are told to reach the server at the host's Tailscale IP
# (~/.config/opencode/service.json hostname), so the per-host table below
# stays — it advertises the address and decides the bind.
#
# Ports: 49374 nicky, 49375 aeiuno (the OpenCode default is 49374 for every
# user, which would collide for two adults on one host).
#
# Auto-start needs lingering: the NixOS hosts set users.users.<name>.linger
# next to nicky's existing line. laptop-p16 is in repair at the time of
# writing and will be reinstalled from scratch with NixOS when it returns;
# its Tailscale IP below is its stable tailnet address (recorded from
# `tailscale status` while offline) — verify it boots into this module then.
{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.opencode.serve;
  hn = config.commonHm.hostName;

  # Tailscale IPv4 addresses of the five fleet hosts, from `tailscale status`
  # (2027-01-02, laptop-xps). Addresses in 100.64.0.0/10 are stable per node.
  tailscaleIP = {
    laptop-hera = "100.102.244.153";
    laptop-p16 = "100.75.179.87";
    laptop-xps = "100.121.39.83";
    desktop-leto = "100.107.22.38";
    server-nike = "100.127.178.118";
  };

  hostname = tailscaleIP.${hn} or (throw "opencode.serve: no Tailscale IP recorded for host '${hn}'");

  # Two adults share every host; give aeiuno her own port.
  port = if config.home.username == "aeiuno" then 49375 else 49374;
in
{
  options.opencode.serve = {
    enable = mkEnableOption "the OpenCode background service as a boot-started user unit on the Tailscale address";

    hostname = mkOption {
      type = types.str;
      default = hostname;
      description = ''
        Address written to service.json for clients to connect to — and the
        address opencode actually binds (observed on 2.7.0: the listener
        binds exactly this address, refusing loopback and other interfaces).
        Defaults to this host's Tailscale IP, so fleet devices use a stable
        tailnet-only address; the firewall rules are a second gate.
      '';
    };

    port = mkOption {
      type = types.port;
      default = port;
      description = ''
        TCP port of the service. Defaults to 49374 for nicky and 49375 for
        aeiuno so the two adults do not collide on a shared host.
      '';
    };
  };

  config = mkIf cfg.enable {
    systemd.user.services.opencode-serve = {
      Unit = {
        Description = "OpenCode background service (web UI + TUI server) on the Tailscale address";
      };
      Install.WantedBy = [ "default.target" ];
      Service = {
        Type = "simple";
        # No wait for tailscaled needed at boot in practice (the bind address
        # appears when tailscaled logs in; systemd restarts cover the gap).
        ExecStart = "${pkgs.opencode}/bin/opencode serve --service";
        Restart = "on-failure";
        RestartSec = "5s";
        # A boot-started user unit inherits no session PATH; agent sessions
        # spawn tools (git, ...), so give it the system + per-user profiles.
        Environment = [ "PATH=/run/current-system/sw/bin:/etc/profiles/per-user/%u/bin" ];
      };
    };

    # service.json is how clients find the server (hostname/port) and it also
    # holds the server-generated password, so this must MERGE, not overwrite:
    # set our two keys, preserve everything opencode wrote. Written 0600 — the
    # password is the only gate on a tailnet-reachable server. Idempotent: a
    # no-op when the keys already match, so activations never rotate anything.
    home.activation.opencodeServeConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      ${pkgs.python3}/bin/python3 - "${config.home.homeDirectory}" ${builtins.toJSON cfg.hostname} '${toString cfg.port}' <<'PYEOF'
      import json, os, sys

      home, hostname, port = sys.argv[1], sys.argv[2], int(sys.argv[3])
      path = os.path.join(home, ".config", "opencode", "service.json")
      data = {}
      if os.path.exists(path):
          try:
              with open(path, encoding="utf-8") as fh:
                  data = json.load(fh)
              if not isinstance(data, dict):
                  raise ValueError("not a JSON object")
          except Exception as exc:
              print(f"opencode-serve: cannot parse {path}: {exc}; leaving it untouched", file=sys.stderr)
              sys.exit(0)
      wanted = {"hostname": hostname, "port": port}
      if all(data.get(key) == value for key, value in wanted.items()):
          sys.exit(0)
      data.update(wanted)
      os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
      fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
      os.fchmod(fd, 0o600)
      with os.fdopen(fd, "w", encoding="utf-8") as out:
          json.dump(data, out, indent=2)
          out.write("\n")
      print(f"opencode-serve: wrote {path} (hostname/port; opencode-owned keys preserved)")
      PYEOF
    '';
  };
}
