# Prometheus for the LLM fleet: scrapes the inference engines and the LiteLLM
# rank gateway. Designed to run on nestor (the Synology DS718+ NixOS guest),
# never on an inference host: scraping costs an engine one HTTP render of
# counters it maintains anyway, while the monitoring stack's own RAM (see
# docs in hosts/nestor/README.md) stays off the GPU hosts.
#
#   imports = [ ../../services/monitoring/prometheus.nix ];
#   services.monitoring.prometheus.enable = true;
#
# Scrape sources, by phase:
#   llama.cpp :8082/metrics — native Prometheus text, already enabled on the
#     qwen4-fast unit (--metrics, packages/qwen4-fast/home.nix). On from the
#     start.
#   LiteLLM :4000/metrics — behind scrapeLiteLLM; requires the proxy's
#     prometheus callback (litellm_settings.callbacks in
#     services/litellm-proxy.nix), which is deliberately NOT enabled yet:
#     flip that only after this stack is confirmed working end to end.
#     NOTE for that phase: LiteLLM's /metrics may require the master key -
#     verify against the pinned 1.86.0 source before wiring credentials
#     (agenix on nestor) into the scrape config.
#   Strata :8080/metrics — rich JSON (engine/live/requests/hardware/history,
#     the data behind Strata's monitor+about views), auth-gated by the
#     literal key "strata" (packages/strata/home.nix apiKey default). Scraped
#     through services.prometheus.exporters.json with the mapping in
#     ./exporters/strata-json.yml; behind scrapeStrata until the mapping is
#     confirmed on live data.
{ config, lib, ... }:

with lib;

let
  cfg = config.services.monitoring.prometheus;
in
{
  options.services.monitoring.prometheus = {
    enable = mkEnableOption ''
      the fleet Prometheus scraping the LLM engines and the LiteLLM proxy.
      Part of the nestor monitoring stack; see hosts/nestor/README.md
    '';

    llamaCppTarget = mkOption {
      type = types.str;
      default = "server-nike:8082";
      description = ''
        Host:port of the qwen4-fast llama-server. Its `--metrics` endpoint
        serves Prometheus text natively. `server-nike` resolves over the
        tailnet (MagicDNS) from nestor; nike's nftables privateNetRules
        already accept tailnet+LAN sources on :8082.
      '';
    };

    litellmTarget = mkOption {
      type = types.str;
      default = "server-nike:4000";
      description = ''
        Host:port of the LiteLLM rank gateway. Only scraped when
        scrapeLiteLLM is on (which presumes the proxy's prometheus callback
        is enabled).
      '';
    };

    strataTarget = mkOption {
      type = types.str;
      default = "http://server-nike:8080/metrics";
      description = ''
        Full URL of the Strata server's JSON /metrics, scraped via the json
        exporter when scrapeStrata is on. The exporter's ?target= parameter
        must include the scheme: json_exporter 0.7.0 (the pinned version)
        panics with a nil dereference on scheme-less URLs (seen in the
        nestor VM smoke test).
      '';
    };

    scrapeLiteLLM = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Scrape the LiteLLM proxy's /metrics. Do not enable before the
        prometheus callback is added to services/litellm-proxy.nix and
        verified against the pinned LiteLLM source, including whether the
        endpoint requires the master key.
      '';
    };

    scrapeStrata = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Scrape Strata's JSON /metrics through the json exporter (port 7979)
        using the module mapping in exporters/strata-json.yml.
      '';
    };

    retentionTime = mkOption {
      type = types.str;
      default = "15d";
      description = ''
        TSDB retention. At this fleet's scrape volume (a few KB per target
        every 15 s) even 15 d is tens of MB of disk.
      '';
    };
  };

  config = mkIf cfg.enable {
    services.prometheus = {
      enable = true;
      listenAddress = "0.0.0.0";
      port = 9090;
      inherit (cfg) retentionTime;

      scrapeConfigs = [
        {
          job_name = "llamacpp-qwen4-fast";
          scrape_interval = "15s";
          static_configs = [ { targets = [ cfg.llamaCppTarget ]; } ];
        }
      ]
      ++ optional cfg.scrapeLiteLLM {
        job_name = "litellm-proxy";
        scrape_interval = "15s";
        static_configs = [ { targets = [ cfg.litellmTarget ]; } ];
      }
      ++ optional cfg.scrapeStrata {
        job_name = "strata";
        scrape_interval = "15s";
        metrics_path = "/probe";
        params = {
          module = [ "strata" ];
        };
        static_configs = [ { targets = [ cfg.strataTarget ]; } ];
        # The exporter answers on nestor itself; the real target travels
        # as the ?target= parameter (the json exporter's documented probe
        # pattern, prometheus-community/json_exporter README).
        relabel_configs = [
          {
            source_labels = [ "__address__" ];
            target_label = "__param_target";
          }
          {
            source_labels = [ "__param_target" ];
            target_label = "instance";
          }
          {
            target_label = "__address__";
            replacement = "127.0.0.1:${toString config.services.prometheus.exporters.json.port}";
          }
        ];
      };
    };

    services.prometheus.exporters.json = {
      enable = cfg.scrapeStrata;
      # builtins.path copies the file into the store: a plain ./relative
      # path is a store path only when this module itself is imported from
      # the store (the fleet's flake builds). Imported straight from a
      # worktree (VM smoke tests), a relative path would stay on disk and
      # the exporter's unprivileged user could not read it (permission
      # denied, seen in the nestor VM test).
      configFile = builtins.path {
        path = ./exporters/strata-json.yml;
        name = "strata-json.yml";
      };
    };
  };
}
