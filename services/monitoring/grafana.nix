# Grafana: the monitoring UI on top of the nestor Prometheus
# (services/monitoring/prometheus.nix). Provisions its Prometheus datasource
# and the fleet dashboard (./dashboards) declaratively; the admin password
# stays Grafana's default (admin/admin, forced reset at first login) because
# the UI is reachable from the LAN/tailnet only (nestor's privateNetRules).
{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.services.monitoring.grafana;
in
{
  options.services.monitoring.grafana = {
    enable = mkEnableOption ''
      the fleet Grafana UI. Pairs with services.monitoring.prometheus on the
      same host (the datasource points at loopback by default)
    '';

    prometheusUrl = mkOption {
      type = types.str;
      default = "http://127.0.0.1:9090";
      description = ''
        URL of the Prometheus datasource Grafana provisions. Loopback is
        right when Prometheus runs on the same host (nestor).
      '';
    };
  };

  config = mkIf cfg.enable {
    services.grafana = {
      enable = true;
      settings.server = {
        http_addr = "0.0.0.0";
        http_port = 3000;
      };
      # Grafana 13 requires an explicit secret key (26.05 assertion on
      # services.grafana.settings.security.secret_key). We store no secrets
      # in Grafana's database (no alert channels, no datasource credentials),
      # so a host-local random key is enough. Committing one to the store
      # would be worse than useless: every host would share it. Grafana's
      # file provider ($__file{...}) reads the key from a root-created
      # 0600 file at service start (generated in preStart below).
      settings.security.secret_key = "$__file{${config.services.grafana.dataDir}/secret-key}";
      provision = {
        enable = true;
        datasources.settings = {
          apiVersion = 1;
          datasources = [
            {
              name = "Prometheus";
              uid = "prometheus";
              type = "prometheus";
              url = cfg.prometheusUrl;
              isDefault = true;
            }
          ];
        };
        dashboards.settings = {
          apiVersion = 1;
          providers = [
            {
              name = "fleet";
              orgId = 1;
              folder = "LLM fleet";
              type = "file";
              # Store copy, same reason as the exporter configFile in
              # prometheus.nix: grafana's unprivileged user cannot read a
              # dashboards dir that lives inside a user's home worktree
              # when this module is imported from disk.
              options.path = builtins.path {
                path = ./dashboards;
                name = "grafana-dashboards";
              };
            }
          ];
        };
      };
    };

    # Generate the Grafana secret key once per host (see the secret_key
    # comment above). Runs as a separate root oneshot, NOT in grafana's
    # preStart: grafana.service's SystemCallFilter blocks the chown the
    # key file needs (Bad system call, core dumped - seen in the nestor
    # VM smoke test).
    systemd.services.grafana-secret-key = {
      description = "Generate the Grafana secret key once per host";
      before = [ "grafana.service" ];
      after = [ "local-fs.target" ];
      wantedBy = [ "grafana.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        key="${config.services.grafana.dataDir}/secret-key"
        ${pkgs.coreutils}/bin/mkdir -p "${config.services.grafana.dataDir}"
        if [ ! -s "$key" ]; then
          tmp="$key.tmp"
          ${pkgs.openssl}/bin/openssl rand -hex 32 > "$tmp"
          ${pkgs.coreutils}/bin/chown grafana:grafana "$tmp"
          ${pkgs.coreutils}/bin/chmod 600 "$tmp"
          ${pkgs.coreutils}/bin/mv "$tmp" "$key"
        fi
      '';
    };
  };
}
