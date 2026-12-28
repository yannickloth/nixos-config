# Global opencode configuration for nicky: the LiteLLM rank gateway
# (services/litellm-proxy.nix) as the primary provider — in front of every
# local + paid backend — plus one DIRECT provider per backend, so the
# subscription and other models stay usable when the gateway itself is
# down (the proxy host offline, its litellm unit failed, or the Tailscale
# path gone). Both paths share one model card per model; see the shared
# *Models bindings and DIRECT PROVIDERS below.
#
# The proxy owns routing, intra-rank failover (deployment order), cross-rank
# fallbacks, retries, timeouts and cost tracking — see
# docs/litellm-proxy-design.md. Model names below are rank names for the ladder
# (docs/ai-ranks.md — every model of every ranked provider holds a rank slot)
# plus one explicit name per ranked model, spelled like its upstream id, for
# callers that want the model itself. The unranked pool is CheaperInference only
# (plus glm-5.3-payg, the proxy alias for the cash twin of the Coding Plan's
# glm-5.3). The proxy
# runs on server-nike and on laptop-p16 (same config). A host uses the local
# instance when it runs one (server-nike and laptop-p16 →
# http://127.0.0.1:4000/v1, so its ranks keep resolving with no network at
# all, and the proxy does not depend on the Tailscale daemon state), the
# server-nike gateway over Tailscale everywhere else:
# http://server-nike:4000/v1.
#
# API keys are NOT stored here or in the nix store. They are read at runtime via
# opencode's `{file:...}` substitution from per-key files that the
# setupOpenCodeKeys activation script materializes out of
# /etc/secrets/opencode-keys.env (itself decrypted by agenix, see
# services/secrets.nix). The activation runs as the user, who can read that file
# through the `secrets` group. opencode uses litellm-proxy.key (the proxy's
# master key) for the gateway and the backend key files (zai, kimi, deepseek,
# cheaperinference, unsloth) for the direct providers — the same files tools
# that talk to a provider directly already read (the systemone MCP reads
# unsloth.key). The strata providers carry the literal key
# "strata": Strata 0.2.18 requires Bearer STRATA_API_KEY, and that is the
# packages/strata apiKey default — the same value the proxy sends. A host
# that overrides strata.apiKey must update these literals too.
#
# Backends behind the proxy (the proxy config is the source of truth):
#   strata      http://laptop-p16:8080/v1   (Strata on
#                  laptop-p16, and :8080 on server-nike for the local tiers;
#                  key: the literal `strata` (the STRATA_API_KEY default); the
#                  engine's served window is 262144 — `--max-context`
#                  written by `strata launch`, live `n_ctx` 262144 — the same
#                  window as the higher local ranks)
#   unsloth     http://127.0.0.1:8888/v1     (Unsloth Studio on the inference
#                  host; Studio enforces its own per-model context budget)
#   deepseek    https://api.deepseek.com                     (V4 flash/pro: 1M ctx,
#                  384K out)
#   z.ai/GLM    https://api.z.ai/api/coding/paas/v4          (GLM Coding Plan
#                  subscription; NOT the pay-per-token endpoint
#                  https://api.z.ai/api/paas/v4/ — a coding-plan key is rejected
#                  there and never draws the subscription quota)
#   Kimi        https://api.kimi.com/coding/v1               (Kimi Code on the
#                  legacy Allegretto plan: every coding-plan model id is entitled
#                  there, and 1M context on k3.1-pro / k3 is Allegretto's tier;
#                  the pay-per-token platform API (api.moonshot.ai) uses
#                  different IDs)
#   cheaper     https://api.cheaperinference.com/v1          (wallet-backed
#                  OpenAI/Anthropic-compatible gateway, ci_live_... keys)
{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  keyfile = name: "{file:~/.config/opencode/keys/${name}.key}";
  hn = config.commonHm.hostName;
  # True where the user runs local inference engines: the DIRECT providers for
  # Strata and Unsloth Studio (see the optionalAttrs block inside `providers`)
  # and the local System One MCP server (the LiteLLM proxy itself is reachable
  # from every host over Tailscale, so the proxy provider is not gated by this).
  hasLocalInference = hn == "laptop-p16" || hn == "server-nike";

  # The proxy gateway this host's opencode/pi/hermes talk to. server-nike and
  # laptop-p16 each run their own litellm-proxy instance
  # (services/litellm-proxy.nix). server-nike is the primary. laptop-p16's
  # instance forwards every model to server-nike first and falls back to its
  # local deployments when server-nike is unreachable, so its loopback
  # endpoint still answers during a Tailscale outage, one failover step later.
  # CachyOS on laptop-p16 runs the same proxy via home-manager
  # (packages/litellm-proxy/home.nix). Every other host reaches the server-nike
  # instance over Tailscale.
  proxyBaseURL =
    if hn == "laptop-p16" || hn == "server-nike" then
      "http://127.0.0.1:4000/v1"
    else
      "http://server-nike:4000/v1";

  # Unsloth Studio on this host (nicky's instance runs on every host: container
  # backend on server-nike and laptop-p16, native backend with Unsloth Desktop
  # on laptop-xps, laptop-hera and desktop-leto). Local loopback: Studio's
  # keyless-localhost access admits loopback requests, and the inference hosts
  # keep the Studio key matching the shared secret's key (the strataGpuHandoff
  # hook reads the same unsloth.key against the local Studio).
  studioBaseURL = "http://127.0.0.1:8888/v1";

  # System One Decision MCP — same Studio as studioBaseURL. On laptop-p16
  # (NixOS) the local Studio serves it, so the decision prompts stay on the
  # machine; everywhere else (CachyOS p16, server-nike) the server-nike
  # Studio endpoint is the proven path.
  systemoneMcpURL =
    if hn == "laptop-p16" && !config.commonHm.isCachyOS then
      "http://127.0.0.1:8888/mcp/decisions/"
    else
      "http://server-nike:8888/mcp/decisions/";

  # ---------------------------------------------------------------------------
  # ArtCraft "Crafting Apps" MCP servers (packages/craft-apps).
  #
  # Every Craft app ships <app>-cli with an `mcp` subcommand: a Model Context
  # Protocol server on stdio (JSON-RPC). It is headless by default — an
  # in-process engine, no window — so the agent works with the app closed, and
  # opencode starts the server itself when a session needs it. Guide:
  # https://craft.wiki/apps/connect-ai/overview/ ; per-app detail in each repo's
  # docs/mcp.md.
  #
  # File access is opt-in. On the apps that take automation roots, a direction
  # with no root grants NONE of that access, so the roots below are what makes
  # their file tools (open / save / export) usable at all. They point at the
  # agent's own workspace, ~/craft, with a dedicated output folder ~/craft/out:
  # the wiki's "give it a folder of its own to work in", and upstream's advice
  # to keep the write root a dedicated output folder rather than a whole
  # project — an agent holding a write root may replace files under it.
  # home.activation.setupCraftWorkspace creates the folders: a missing root is
  # a startup error for these servers, not a silent no-op. Add shared inputs
  # (photos, documents) by appending to craftReadRoots; keep craftWriteRoots
  # narrow.
  craftPkgs = import ../packages/craft-apps { inherit pkgs; };
  craftWorkspace = "${config.home.homeDirectory}/craft";
  craftReadRoots = [ craftWorkspace ];
  craftWriteRoots = [ "${craftWorkspace}/out" ];

  # Confinement flags per app, measured on the versions pinned in
  # packages/craft-apps (each CLI's `mcp --help`, plus a probe run):
  #   "automation" -> --automation-read-root DIR (repeatable) and
  #                    --automation-write-root DIR
  #   "short"      -> --read-root DIR and --write-root DIR (texturecraft,
  #                    materialcraft; the --automation-* spellings work there too)
  #   "none"       -> the CLI takes no confinement flags, so pass none:
  #                    filmcraft and gridcraft (no root options), stencilcraft
  #                    (mcp takes --control PORT only), lightcraft (its folder
  #                    argument is photos to import, not a limit). cadcraft
  #                    used to be one of them, but 0.22.1 gained the
  #                    --automation-* roots, so it moved to the default.
  craftRootArgs =
    roots:
    if roots == "automation" then
      (map (d: [
        "--automation-read-root"
        d
      ]) craftReadRoots)
      ++ (map (d: [
        "--automation-write-root"
        d
      ]) craftWriteRoots)
    else if roots == "short" then
      (map (d: [
        "--read-root"
        d
      ]) craftReadRoots)
      ++ (map (d: [
        "--write-root"
        d
      ]) craftWriteRoots)
    else
      [ ];

  # One opencode MCP server entry for a Craft app. `disabled = false` keeps it
  # in every session; set it true to hide one app's tool catalog.
  craftServer =
    app:
    {
      roots ? "automation",
      extraArgs ? [ ],
    }:
    {
      type = "local";
      command = [
        "${craftPkgs.${app}}/bin/${app}-cli"
        "mcp"
      ]
      ++ extraArgs
      ++ flatten (craftRootArgs roots);
      disabled = false;
    };

  # The eighteen apps of https://getartcraft.com/apps, in the site's order.
  craftServers = mapAttrs (app: cfg: craftServer app cfg) {
    photocraft = { };
    vectorcraft = { };
    filmcraft = {
      roots = "none";
    };
    # LightCraft takes no confinement flags (its folder argument is photos to
    # import, not a limit), and deliberately no --library either: a library
    # opens in one program at a time (upstream's own lock), and these servers
    # are per opencode session — with several agent sessions on one machine,
    # the first to hold the fixed library path wins and every later server
    # refuses to start (measured 2026-11-24: "This library is already open in
    # lightcraft-cli ... process NNNN on this computer", which left every
    # other session's lightcraft tools missing). Headless sessions therefore
    # run in memory: import photos per task, export results. Persistent
    # library work goes through the app instead: start
    # `lightcraft --control 7980`, connect `mcp --connect 127.0.0.1:7980`.
    lightcraft = {
      roots = "none";
    };
    pdfcraft = { };
    effectcraft = { };
    # filmcraft, lightcraft, stencilcraft and gridcraft take no confinement
    # flags (see their entries below), so they are `roots = "none"`. anicraft
    # is not one of them: `anicraft-cli mcp` refuses to start without both
    # --automation-read-root and --automation-write-root, so `roots = "none"`
    # left that server dead in every session — and the only trace was the
    # server's own stderr, which is why it went unnoticed. It takes the same
    # automation confinement as the other editing apps.
    anicraft = { };
    designcraft = { };
    figcraft = { };
    texturecraft = {
      roots = "short";
    };
    materialcraft = {
      roots = "short";
    };
    soundcraft = { };
    wordcraft = { };
    deckcraft = { };
    # CADCraft 0.22.1 takes the automation roots (0.21.0 took no confinement
    # flags, so this entry used to be `roots = "none"`); default automation.
    cadcraft = { };
    # StencilCraft's CLI has no root flags either: `mcp` is stdio-only with an
    # optional `--control PORT` bridge to the open app (measured on 0.1.0).
    stencilcraft = {
      roots = "none";
    };
    gridcraft = {
      roots = "none";
    };
    # Craft Anything keeps its evidence, memory and journal in --project.
    # No --allow-run (tools that run code on this machine without asking), no
    # --deep, no --restricted: the defaults keep approvals with the person.
    craft-anything = {
      roots = "none";
      extraArgs = [
        "--project"
        "${craftWorkspace}/craft-anything"
      ];
    };
  };

  # ---------------------------------------------------------------------------
  # Shared model cards — one definition per model, referenced by BOTH paths:
  # providers.proxy (the gateway's explicit ids and unranked pool) and the
  # direct per-backend providers below (see DIRECT PROVIDERS). Grouped by
  # backend, so a new model card lands on the gateway and on that backend's
  # direct provider in one edit.
  #
  # Display-name rule (the picker searches on id + name, so the name decides
  # what a search returns):
  #   - a concrete model card names the model and its backend only — never a
  #     rank name, so searching a rank returns ranks and nothing else;
  #   - a rank card names the rank and its role only — never a model name, so
  #     searching a model returns models and nothing else.
  # The rank↔model mapping lives in services/litellm-proxy.nix and
  # docs/ai-ranks.md, where a model swap can update it in one place.
  # ---------------------------------------------------------------------------

  # Kimi Code (legacy Allegretto plan: all six ids are entitled, and the
  # 1M context on k3.1-pro / k3 is Allegretto's 1M tier).
  kimiModels = {
    "k3.1-pro" = {
      name = "k3.1-pro @ Kimi (subscription)";
      reasoning = true;
      attachment = true; # Kimi model table: image+video; live pixel test
      # 2026-11-17 on the K3.1 Pro line answered correctly
      limit = {
        context = 1048576;
        output = 131072;
      };
    };
    "k3" = {
      name = "k3 @ Kimi (subscription)";
      reasoning = true;
      attachment = true; # Kimi model table: image+video; live pixel tests
      # 2026-09 answered correctly
      limit = {
        context = 1048576;
        output = 131072;
      };
    };
    "k3-256k" = {
      name = "k3-256k @ Kimi (subscription, 262K window)";
      reasoning = true;
      attachment = true; # Kimi model table: image only (no video)
      limit = {
        context = 262144;
        output = 131072;
      };
    };
    "kimi-for-coding" = {
      name = "kimi-for-coding @ Kimi (subscription, K2.8)";
      reasoning = true;
      attachment = true; # Kimi model table: image+video; live /v1/models
      # reports supports_image_in true and a live pixel test on this id
      # answered correctly (supersedes the old endpoint finding)
      limit = {
        context = 1048576;
        output = 131072;
      };
    };
  };

  # Z.ai Coding Plan (subscription quota, coding endpoint only).
  zaiModels = {
    "glm-5.3" = {
      name = "glm-5.3 @ Z.ai Coding Plan (subscription)";
      reasoning = true;
      # GLM-5.3 is text-only by provider spec.
      limit = {
        context = 1000000;
        output = 131072;
      };
    };
    "glm-5.3-flash" = {
      name = "glm-5.3-flash @ Z.ai Coding Plan (subscription)";
      reasoning = true;
      attachment = true; # the GLM-5.3 series' multimodal line
      limit = {
        context = 1000000;
        output = 131072;
      };
    };
    "glm-5-turbo" = {
      name = "glm-5-turbo @ Z.ai Coding Plan (subscription, 200K window)";
      reasoning = true;
      limit = {
        context = 200000;
        output = 131072;
      };
    };
  };

  # DeepSeek API (pay-per-token).
  deepseekModels = {
    "deepseek-flash" = {
      name = "deepseek-flash @ DeepSeek (paid)";
      reasoning = true;
      attachment = true;
      limit = {
        context = 1048576;
        output = 393216;
      };
    };
    "deepseek-v4-pro" = {
      name = "deepseek-v4-pro @ DeepSeek (paid)";
      reasoning = true;
      limit = {
        context = 1048576;
        output = 393216;
      };
    };
  };

  # Unranked pay-as-you-go pool (CheaperInference only; explicit selection).
  # No model of the ranked providers is unranked; this pool is the reseller's
  # OpenAI/Anthropic catalogue.
  cheaperModels = {
    "deepseek-v4.1-flash" = {
      name = "deepseek-v4.1-flash @ CheaperInference (paid)";
      reasoning = true;
      attachment = true;
      limit = {
        context = 1048576;
        output = 393216;
      };
    };
    "gpt-5.6-luna" = {
      name = "gpt-5.6-luna @ CheaperInference (paid)";
      reasoning = true;
      attachment = true;
      limit = {
        context = 1050000;
        output = 128000;
      };
    };
    "claude-sonnet-5.5" = {
      name = "claude-sonnet-5.5 @ CheaperInference (paid)";
      reasoning = true;
      attachment = true;
      limit = {
        context = 1000000;
        output = 128000;
      };
    };
    "claude-opus-5.5" = {
      name = "claude-opus-5.5 @ CheaperInference (paid)";
      reasoning = true;
      attachment = true;
      limit = {
        context = 1000000;
        output = 128000;
      };
    };
  };

  # CheaperInference's pay-per-token GLM-5.3. The upstream model id is
  # `glm-5.3`; the proxy alias is `glm-5.3-payg` so it never collides with the
  # Coding Plan's `glm-5.3` name. The direct provider must send the real
  # upstream id, so its card uses `glm-5.3`.
  cheaperGlmCard = name: {
    inherit name;
    reasoning = true;
    limit = {
      context = 1000000;
      output = 131072;
    };
  };
  cheaperPaygModel = {
    "glm-5.3-payg" = cheaperGlmCard "glm-5.3-payg @ CheaperInference (paid, per-token)";
  };
  cheaperDirectGlmModel = {
    "glm-5.3" = cheaperGlmCard "glm-5.3 @ CheaperInference (paid, per-token)";
  };

  # The resident Strata model, one per host (one model per engine — a swap
  # costs a full load; see docs/litellm-proxy-design.md "Local model policy").
  # Both inference hosts serve the same model since 2026-12-25: NemoChonk
  # GSQ-RCO-IQ3_S (run.json model_name `nemochonk-gsq-rco-iq3_s`). The ids
  # below are the legacy rank names — they are not Strata catalog ids, so the
  # resident engine answers them regardless. NemoChonk pins its host-RAM
  # experts with cudaHostAlloc (no hugepage pool; see
  # hosts/laptop-p16/laptop-p16.nix). The run config writes --ctx 262144 and
  # the live GET /v1/models reports n_ctx 262144 on both hosts.
  # Measured on server-nike, 2026-12-26: prefill 557 tok/s, decode 9.4 tok/s;
  # prompt and generation share the one 262144 window (serve advertises
  # output 262136: the whole room).
  # input 131072 caps opencode's compaction WINDOW: the summarize request
  # carries the whole conversation (auto-compaction at ~85% of the window =
  # ~111k tokens, a ~200 s prefill), so roughly half the served window stays
  # free as summary output room. At the old full-window cards the summarize
  # prompt itself filled the engine (a 258467-token prompt measured in the
  # engine's last_timings), leaving ~3.7k of output room, and compaction
  # failed with "Compaction summary reached the output token limit"
  # (opencode.log 2026-12-25).
  # output 131072 is what a request may name; serve lowers it to the room the
  # prompt leaves (fit_max_tokens), so the cap costs nothing on long prompts.
  strataModelCard = id: {
    name = "${id} @ Strata (local engine)";
    attachment = true; # the engine reads images (live /v1/models reports
    # input_modalities text+image), so the direct path keeps a vision slot
    # while the gateway is down
    limit = {
      context = 262144;
      input = 131072;
      output = 131072;
    };
  };
  strataModelsNike = {
    "swift-1.5-iq3_s" = strataModelCard "swift-1.5-iq3_s";
  };
  strataModelsP16 = {
    "swift-1.5-iq3_xxs" = strataModelCard "swift-1.5-iq3_xxs";
  };

  # Unsloth Studio on server-nike — the 04-l-sergeant rank's order-2 tier, kept as
  # a last-resort direct path (a Studio call costs a model load). Studio
  # serves the GGUF under the id the proxy fronts; the proxy records its
  # per-model context budget as 128256.
  unslothModels = {
    "unsloth/NVIDIA-Nemotron-3.5-Bolt-E4B-GGUF" = {
      name = "NVIDIA-Nemotron-3.5-Bolt-E4B @ Unsloth Studio (local engine)";
      limit = {
        context = 128256;
        output = 65536;
      };
    };
  };

  # Provider/model definitions shared by opencode and pi.
  #
  # Primary provider: the LiteLLM rank gateway (services/litellm-proxy.nix,
  # on server-nike). The proxy fronts every backend; its config carries the
  # deployment order, fallbacks, timeouts and cost tracking (see
  # docs/litellm-proxy-design.md). This table only carries display names, the
  # researched context/output limits (opencode compacts at limit.context) and
  # the modality flags (consumed by pi).
  #
  # Alongside it, one DIRECT provider per backend exposes the same models
  # without the gateway (see DIRECT PROVIDERS inside `providers` below), so
  # an outage of server-nike, the litellm unit or the Tailscale path never
  # leaves the harnesses without a model.
  #
  # Name classes on the proxy provider, in the order they appear below:
  #   1. rank names (the ladder in docs/ai-ranks.md). A rank is a pure
  #      abstraction over the model holding the slot: multiple models may share
  #      a rank, so a model swap never touches this file;
  #   2. explicit model names — one per ranked model, spelled exactly like the
  #      upstream id, merged in from the shared card bindings above;
  #   3. the unranked pay-as-you-go pool (CheaperInference, with GLM-5.3 as
  #      `glm-5.3-payg` on the proxy and `glm-5.3` on the direct provider).
  # Display names keep the two classes separate (see the shared-card header
  # above): a rank card never names a model, a model card never names a rank.
  # A picker search on "08-l-warrant" therefore returns the warrant ranks only,
  # and a search on "Qwen" returns the Qwen model cards only.
  # Only -v ranks and the model ids whose model really sees images carry
  # `attachment = true`; plain ranks stay text-only by contract.
  providers = {
    proxy = {
      package = "aisdk:@ai-sdk/openai-compatible";
      settings = {
        baseURL = proxyBaseURL;
        apiKey = keyfile "litellm-proxy";
        # 15 min for response headers (default 5): a compaction summarize
        # request prefills the whole compaction window before its first
        # token — 463 s measured at 258k prompt tokens on the local engine
        # (the 2026-12-22/23 "Timed out waiting for response headers"
        # failures). chunkTimeout keeps the 15-min default: once decoding,
        # chunks arrive per token.
        headerTimeout = 900000;
      };
      models = {
        # --- rank ladder: every model of the ranked providers holds a rank slot.
        #     Name: <rank-number>-<l|r>-<rank>[-v]; l = local weights, r = remote
        #     paid API. No fallback crosses the class; `-r-` orders subscription
        #     -> pay-per-token, `-l-` primary engine -> fallback engine. -------
        "04-l-sergeant" = {
          name = "04-l-sergeant — fast executor";
          # order 1 = Strata on server-nike (n_ctx 262144, the served window);
          # order 2 = Studio Nemotron (128256) when the Strata engine cannot
          # answer. input 131072 sizes opencode's compaction window to the
          # slow-prefilling Strata path (see strataModelCard above). output
          # stays 65536 because the order-2 engine's own window is 128256 — a
          # larger advertised output would overstate that tier.
          limit = {
            context = 262144;
            input = 131072;
            output = 65536;
          };
        };
        "08-l-warrant-officer" = {
          name = "08-l-warrant-officer — fast workhorse (local Qwen4; default)";
          # Text-only rank; the vision slot is 08-l-warrant-officer-v. Server-nike
          # serves it from the Qwen4-35B-A3B llama.cpp fast lane (:8082) in a
          # 262144 window; input 131072 sizes opencode's compaction window.
          limit = {
            context = 262144;
            input = 131072;
            output = 32768;
          };
        };
        "08-l-warrant-officer-v" = {
          name = "08-l-warrant-officer-v — multimodal fast workhorse (Qwen4)";
          attachment = true; # Qwen4 fast lane with --mmproj; the -v slot carries
          # the vision contract
          limit = {
            context = 262144;
            input = 131072;
            output = 32768;
          };
        };
        "10-l-second-lieutenant" = {
          name = "10-l-second-lieutenant — local Strata reasoning";
          # input 131072 sizes opencode's compaction window (see
          # strataModelCard above).
          limit = {
            context = 262144;
            input = 131072;
            output = 32768;
          };
        };
        "11-l-lieutenant" = {
          name = "11-l-lieutenant — deep reasoning";
          reasoning = true;
          # Text-only rank; the vision slot is 11-l-lieutenant-v (same model).
          # Context is the window the engine actually SERVES, not a native
          # model claim: the run config writes --ctx 262144 and live
          # `GET :8080/v1/models` reports n_ctx 262144 on both hosts.
          # output 131072 — maximized for this rank (2026-12-26, after the
          # compaction summaries died at the old 65536 cap): the engine clamps
          # a request to the room the prompt leaves (fit_max_tokens), so the
          # raised cap costs nothing on long prompts and doubles the budget
          # on short ones. Physical bound: prompt + output share the one
          # 262144 window, and at the measured 9.4 tok/s a full-cap answer
          # would run for hours — the model's stop token is the practical
          # limit, not the card. input 131072 keeps opencode's compaction
          # window at half the served window so the summarize request
          # (~111k tokens, ~200 s prefill at the measured 557 tok/s) leaves
          # ~150k of output room; see strataModelCard above.
          limit = {
            context = 262144;
            input = 131072;
            output = 131072;
          };
        };
        "11-l-lieutenant-v" = {
          name = "11-l-lieutenant-v — deep reasoning, multimodal";
          reasoning = true;
          attachment = true; # same model as 11-l-lieutenant; the -v slot carries vision
          # Same deployment, same served window and limits as `11-l-lieutenant`
          # (see above).
          limit = {
            context = 262144;
            input = 131072;
            output = 131072;
          };
        };
        "12-r-captain" = {
          name = "12-r-captain — cheap fast coding (paid)";
          reasoning = true;
          # Text-only rank (deepseek-flash); the vision slot is 12-r-captain-v.
          limit = {
            context = 1048576;
            output = 393216;
          };
        };
        "12-r-captain-v" = {
          name = "12-r-captain-v — cheap fast coding, multimodal (paid)";
          reasoning = true;
          attachment = true; # deepseek-flash: input_modalities [text, image]
          limit = {
            context = 1048576;
            output = 393216;
          };
        };
        "13-r-captain-commandant" = {
          name = "13-r-captain-commandant — mid paid coding (paid)";
          reasoning = true;
          # No -v sibling: glm-5-turbo and deepseek-v4-pro are both text-only.
          # Group max: the Z.ai row serves 200K, deepseek-v4-pro 1M, so the
          # pre-call check keeps a long prompt on the DeepSeek deployment.
          limit = {
            context = 1048576;
            output = 393216;
          };
        };
        "14-r-major" = {
          name = "14-r-major — strong coding, not frontier (paid)";
          reasoning = true;
          # Deployments: kimi-for-coding (K2.8) -> glm-5.3-flash -> deepseek-v4-pro.
          # Text-only by rank contract (plain rank): all three deployments are
          # image-capable, but images are addressed to 14-r-major-v.
          limit = {
            context = 1048576;
            output = 131072;
          };
        };
        "14-r-major-v" = {
          name = "14-r-major-v — strong coding, multimodal (paid)";
          reasoning = true;
          attachment = true; # kimi-for-coding (K2.8, image+video) then
          # glm-5.3-flash (Z.ai multimodal line, 3x quota)
          limit = {
            context = 1048576;
            output = 131072;
          };
        };
        "15-r-lieutenant-colonel" = {
          name = "15-r-lieutenant-colonel — frontier coding (paid)";
          reasoning = true;
          # Deployments: glm-5.3 @ Z.ai -> k3 -> k3-256k @ Kimi.
          # Group max: k3 serves 1,048,576; glm-5.3 1M; k3-256k 262K.
          limit = {
            context = 1048576;
            output = 131072;
          };
        };
        "15-r-lieutenant-colonel-v" = {
          name = "15-r-lieutenant-colonel-v — frontier multimodal (paid)";
          reasoning = true;
          attachment = true;
          limit = {
            context = 1048576;
            output = 131072;
          };
        };
        "16-r-brigadier-general" = {
          name = "16-r-brigadier-general — flagship (paid)";
          reasoning = true;
          # Text-only rank; the vision slot is 16-r-brigadier-general-v. Thinking
          # cannot be disabled on k3.1-pro — the proxy pins reasoning_effort.
          limit = {
            context = 1048576;
            output = 131072;
          };
        };
        "16-r-brigadier-general-v" = {
          name = "16-r-brigadier-general-v — flagship multimodal (paid)";
          reasoning = true;
          attachment = true; # Kimi model table: image+video; live test OK
          limit = {
            context = 1048576;
            output = 131072;
          };
        };

        # --- explicit model names + the unranked pay-as-you-go pool: the
        #     cards are merged in from the shared per-backend bindings above
        #     (kimiModels, zaiModels, deepseekModels, cheaperModels, and the
        #     proxy's pay-per-token GLM alias). One card per model serves BOTH
        #     paths — except CheaperInference's GLM, whose upstream id is
        #     `glm-5.3` and whose proxy alias is `glm-5.3-payg`.
      }
      // kimiModels
      // zaiModels
      // deepseekModels
      // cheaperModels
      // cheaperPaygModel;
    };

    # -----------------------------------------------------------------------
    # DIRECT PROVIDERS — the same backends the proxy fronts, reachable
    # WITHOUT the LiteLLM gateway. The gateway is one service on one host:
    # if server-nike is down, its litellm unit fails, or the Tailscale path
    # is gone, every rank above is unreachable too. Each provider here talks
    # to the backend itself, with the key files setupOpenCodeKeys already
    # materializes for direct tools (and a literal key for Strata, which
    # accepts anything). Model cards are the shared *Models bindings above:
    # one card per model serves both paths.
    #
    # Selection is explicit: neither opencode nor pi fails over across
    # providers, so when the gateway is down, switch in the model picker
    # (for example zai/glm-5.3, kimi/k3.1-pro, strata-p16/swift-1.5-iq3_xxs).
    # The provider name is the cost class: zai and kimi draw subscription
    # quota (the same plans the proxy's subscription deployments draw),
    # deepseek and cheaperinference are pay-per-token, and the
    # strata/unsloth engines are local hardware.
    #
    # Reasoning depth is not pinned here. The proxy pins reasoning_effort only
    # on glm-5.3 / glm-5.3-flash (max) and k3.1-pro (high); its other Kimi and
    # Z.ai deployments are unpinned. On the direct path the provider defaults
    # cover it: Z.ai GLM-5.3 / GLM-5.3-Flash always think (default max), Kimi
    # k3.1-pro cannot disable thinking (default high), and the unpinned ids
    # keep their provider defaults.
    # -----------------------------------------------------------------------

    # Z.ai Coding Plan — subscription quota; the coding endpoint only (a plan
    # key is rejected on the pay-per-token endpoint api.z.ai/api/paas/v4).
    zai = {
      package = "aisdk:@ai-sdk/openai-compatible";
      settings = {
        baseURL = "https://api.z.ai/api/coding/paas/v4";
        apiKey = keyfile "zai";
      };
      models = zaiModels;
    };

    # Kimi Code (legacy Allegretto plan) — same endpoint and ids the proxy
    # fronts, minus the gateway hop.
    kimi = {
      package = "aisdk:@ai-sdk/openai-compatible";
      settings = {
        baseURL = "https://api.kimi.com/coding/v1";
        apiKey = keyfile "kimi";
      };
      models = kimiModels;
    };

    # DeepSeek API — pay-per-token.
    deepseek = {
      package = "aisdk:@ai-sdk/openai-compatible";
      settings = {
        baseURL = "https://api.deepseek.com";
        apiKey = keyfile "deepseek";
      };
      models = deepseekModels;
    };

    # CheaperInference — wallet-backed pay-as-you-go pool.
    cheaperinference = {
      package = "aisdk:@ai-sdk/openai-compatible";
      settings = {
        baseURL = "https://api.cheaperinference.com/v1";
        apiKey = keyfile "cheaperinference";
      };
      models = cheaperModels // cheaperDirectGlmModel;
    };

  }
  // optionalAttrs hasLocalInference {
    # Direct Strata provider (NemoChonk on :8080; the proxy rows send the
    # legacy swift-1.5-* ids) plus the separate Qwen4 fast lane on :8082,
    # addressed through the proxy. Direct calls pin Strata :8080; Strata 0.2.18
    # requires Bearer STRATA_API_KEY; the literal "strata" below is the
    # packages/strata apiKey default — the same value the proxy sends.
    # Only reachable when the user runs Strata locally (inference hosts).
    #
    # Gated with optionalAttrs at the Nix level, NOT lib.mkIf: `providers` is a
    # plain let-binding, so the module system never sees the nested value and a
    # false mkIf would serialize the raw {_type = "if", ...} struct into the
    # generated opencode.json as a broken provider entry (measured 2026-11-25).
    strata-nike = {
      package = "aisdk:@ai-sdk/openai-compatible";
      settings = {
        baseURL = "http://server-nike:8080/v1";
        apiKey = "strata";
        # Same compaction-prefill budget as the proxy provider (see there).
        headerTimeout = 900000;
      };
      models = strataModelsNike;
    };

    # Unsloth Studio on this host — the 04-l-sergeant rank's order-2 tier; a
    # last-resort direct path (a Studio call costs a model load). Only
    # reachable when the user runs Unsloth Studio locally.
    unsloth = {
      package = "aisdk:@ai-sdk/openai-compatible";
      settings = {
        baseURL = studioBaseURL;
        apiKey = keyfile "unsloth";
      };
      models = unslothModels;
    };
  }
  // optionalAttrs (hn == "laptop-p16") {
    # laptop-p16's Strata engine, addressed directly from the host itself.
    # Kept only on laptop-p16 (its own config is left as is); other hosts must
    # not hold a direct reference while laptop-p16 is in repair and offline.
    strata-p16 = {
      package = "aisdk:@ai-sdk/openai-compatible";
      settings = {
        baseURL = "http://laptop-p16:8080/v1";
        apiKey = "strata";
        # Same compaction-prefill budget as the proxy provider (see there).
        headerTimeout = 900000;
      };
      models = strataModelsP16;
    };
  };

  # Credential files materialized by setupOpenCodeKeys, keyed by the environment
  # variable name the other tools use. Each variable lists the URLs under which
  # the shared opencode-keys secret may store that key (first existing wins).
  keySource = {
    LITELLM_MASTER_KEY = [
      "http://server-nike:4000/v1"
      "http://127.0.0.1:4000/v1"
    ];
    UNSLOTH_API_KEY = [
      "http://server-nike:8888/v1"
      "http://127.0.0.1:8888/v1"
    ];
    DEEPSEEK_API_KEY = [ "https://api.deepseek.com" ];
    ZAI_CODING_API_KEY = [
      "https://api.z.ai/api/paas/v4/"
      "https://api.z.ai/api/coding/paas/v4"
    ];
    KIMI_CODE_API_KEY = [ "https://api.kimi.com/coding/v1" ];
    CHEAPERINFERENCE_API_KEY = [ "https://api.cheaperinference.com/v1" ];
  };
  keyFileForEnv = {
    LITELLM_MASTER_KEY = "litellm-proxy.key";
    UNSLOTH_API_KEY = "unsloth.key";
    DEEPSEEK_API_KEY = "deepseek.key";
    ZAI_CODING_API_KEY = "zai.key";
    KIMI_CODE_API_KEY = "kimi.key";
    CHEAPERINFERENCE_API_KEY = "cheaperinference.key";
  };
  fileToEnv = {
    "litellm-proxy" = "LITELLM_MASTER_KEY";
    "unsloth" = "UNSLOTH_API_KEY";
    "deepseek" = "DEEPSEEK_API_KEY";
    "zai" = "ZAI_CODING_API_KEY";
    "kimi" = "KIMI_CODE_API_KEY";
    "cheaperinference" = "CHEAPERINFERENCE_API_KEY";
  };
  providerKeyInfo =
    name:
    let
      key = providers.${name}.settings.apiKey or "";
      prefix = "{file:~/.config/opencode/keys/";
      suffix = ".key}";
      inner = removePrefix prefix key;
      isFile = inner != key && hasSuffix suffix inner;
      fileName = if isFile then removeSuffix suffix inner else null;
    in
    if fileName == null then
      {
        key_env = null;
        literal_key = key;
      }
    else
      {
        key_env = fileToEnv.${fileName} or null;
        literal_key = null;
      };

  defaultModelFor =
    name:
    let
      defaults = {
        proxy = "08-l-warrant-officer";
        zai = "glm-5.3";
        kimi = "k3.1-pro";
        deepseek = "deepseek-flash";
        cheaperinference = "deepseek-v4.1-flash";
        strata-nike = "swift-1.5-iq3_s";
        strata-p16 = "swift-1.5-iq3_xxs";
        unsloth = "unsloth/NVIDIA-Nemotron-3.5-Bolt-E4B-GGUF";
      };
    in
    defaults.${name} or (builtins.head (attrNames providers.${name}.models));

  hermesProviderName = {
    zai = "zai-coding";
    kimi = "kimi-code";
  };
  hermesNames = map (name: hermesProviderName.${name} or name) (attrNames providers);
  hermesProviders = listToAttrs (
    map (
      name:
      let
        provider = providers.${name};
        key = providerKeyInfo name;
        providerName = hermesProviderName.${name} or name;
      in
      {
        name = providerName;
        value = {
          api = provider.settings.baseURL;
          default_model = defaultModelFor name;
          discover_models = false;
          models = mapAttrs (_id: card: {
            context_length = card.limit.context;
          }) provider.models;
        }
        // optionalAttrs (key.key_env != null) { inherit (key) key_env; }
        // optionalAttrs (key.literal_key != null) { api_key = key.literal_key; };
      }
    ) (attrNames providers)
  );

  toolDisplayName = {
    proxy = "LiteLLM gateway";
    zai = "Z.ai Coding Plan";
    kimi = "Kimi Code";
    deepseek = "DeepSeek API";
    cheaperinference = "CheaperInference";
    strata-nike = "Strata (server-nike)";
    strata-p16 = "Strata (laptop-p16)";
    unsloth = "Unsloth Studio";
  };

  # Provider rows for the DeepSeek Harness home patch (all profile routes).
  dshProviderRows = map (
    name:
    let
      provider = providers.${name};
      key = providerKeyInfo name;
    in
    {
      id = "llm-pi-ai-${name}";
      name = "@deepseek-ai/dsh-llm-pi-ai/provider";
      config = {
        provider = name;
        displayName = toolDisplayName.${name} or name;
        api = "openai-completions";
        baseURL = provider.settings.baseURL;
        models = mapAttrsToList (
          id: card:
          {
            inherit id;
            name = card.name or id;
            contextWindow = card.limit.context;
            maxTokens = card.limit.output;
          }
          // optionalAttrs (card.attachment or false) {
            input = [
              "text"
              "image"
            ];
          }
        ) provider.models;
        apiKeyEnv = if key.key_env != null then key.key_env else "STRATA_API_KEY";
      };
    }
  ) (attrNames providers);
  dshPatch = [
    {
      id = "agent-default-model";
      config = {
        provider = "proxy";
        model = "08-l-warrant-officer";
      };
    }
    {
      insert = dshProviderRows;
    }
  ];

  # Provider definitions for Magpie's ~/.config/magpie/providers.json. The
  # activation resolves key_env from the shared keys.json into Magpie's stored
  # `key` field (Magpie does not read process environment variables).
  magpieProviders = map (
    name:
    let
      provider = providers.${name};
      key = providerKeyInfo name;
      baseURL = provider.settings.baseURL;
    in
    {
      id = name;
      name = toolDisplayName.${name} or name;
      models = attrNames provider.models;
      chat = baseURL;
      baseAPI = "chat";
      keyEnv = key.key_env;
      literalKey = key.literal_key;
    }
    // optionalAttrs (name == "proxy") {
      responses = baseURL;
      anthropic = removeSuffix "/v1" baseURL;
    }
  ) (attrNames providers);

  isAdultAIUser = builtins.elem config.home.username [
    "nicky"
    "aeiuno"
  ];

  # pi (pi-coding-agent) reads ~/.pi/agent/models.json. It speaks the same
  # OpenAI-compatible endpoints, but a different schema: api/baseUrl instead of
  # npm/options.baseURL, and contextWindow/maxTokens instead of
  # limit.{context,output}. Its config is generated from `providers` above so
  # the two agents cannot drift apart.
  #
  # pi ships no native catalog for any of these providers (the rank gateway
  # and the direct backends all speak OpenAI-compatible HTTP), so every
  # provider is emitted as a full openai-completions definition.

  # opencode stores keys as {file:...} interpolations; pi resolves a leading
  # "!" as a command at request time. Reuse the very same key files (materialized
  # by setupOpenCodeKeys) instead of exporting a parallel set of variables.
  piKey =
    value:
    let
      inner = removePrefix "{file:" value;
    in
    if inner != value && hasSuffix "}" inner then "!cat ${removeSuffix "}" inner}" else value;

  piModel = id: model: {
    inherit id;
    name = model.name or id;
    reasoning = model.reasoning or false;
    input =
      if model.attachment or false then
        [
          "text"
          "image"
        ]
      else
        [ "text" ];
    contextWindow = model.limit.context;
    maxTokens = model.limit.output;
  };

  # Emit every provider as a full openai-completions definition (pi has no
  # native catalog for any provider defined here).
  piProviders = listToAttrs (
    concatMap (
      name:
      let
        provider = providers.${name};
        options = provider.settings or { };
      in
      optional (options != { }) {
        inherit name;
        value = {
          api = "openai-completions";
          baseUrl = options.baseURL;
          apiKey = piKey options.apiKey;
          models = mapAttrsToList piModel provider.models;
        };
      }
    ) (attrNames providers)
  );
  # The MCP servers this module configures — one definition, rendered into
  # both opencode.json (opencode's shape) and ~/.pi/agent/mcp.json (pi's
  # shape, see piMcpServers). Keeping the data here rather than writing the
  # two files independently is what stops the harnesses from drifting apart.
  mcpServers =
    craftServers
    // optionalAttrs hasLocalInference {
      # System One decision tools straight from local Unsloth Studio, so
      # decisional prompts stay on this machine. Studio serves this
      # itself: routes/systemone.py builds a FastMCP ("Unsloth
      # Decisions") mounted at /mcp/decisions with stateless_http and
      # json_response, exposing one tool, `decide(state, questions)`,
      # whose schema documents the noul / choice / score question types.
      # So there is no vendor client and no npx package to pin; the
      # endpoint runs Laya on CPU (see packages/unsloth-studio/home.nix).
      #
      # Auth is the owner's Studio key — the same file
      # setupOpenCodeKeys materializes as ~/.config/opencode/keys/unsloth.key.
      # /mcp/decisions is wrapped in RequireStudioAuth, which calls
      # security() directly and so bypasses keyless admission: a dummy
      # bearer gets 401 (verified), the real key gets 200. oauth = false
      # because this is a header credential, not an OAuth server.
      #
      # Tools surface as systemone_<tool> (here systemone_decide). If the
      # connection reports 401, the `{file:}` substitution is not being
      # applied inside headers on this OpenCode build; switch to
      # "Bearer {env:UNSLOTH_API_KEY}" and export that variable.
      systemone = {
        type = "remote";
        url = systemoneMcpURL;
        oauth = false;
        disabled = false;
        headers = {
          Authorization = "Bearer ${keyfile "unsloth"}";
        };
      };

      # No Jev MCP here on purpose. The `@jkudish/jev-mcp` stdio server
      # shipped 12 prompt decompositions (screen, verify, noul, find,
      # rerank, classify, decide, compare, extract, audit, review, gate)
      # over the same local System One primitive `systemone_decide`
      # exposes raw — so it added a third-party `npx -y` package that
      # executes JS against this state, and nothing the local plugin
      # does not cover. Those workflows now live in the systemone plugin
      # (llm-harness-plugins/systemone) against the local decision API.
      # Do not re-add a hosted Jev client here: it would send local
      # judgment prompts to a third party.
    }
    //
      optionalAttrs
        (
          pkgs ? rea
          # The AI-unstable overlay is fleet-wide (kids included — see
          # users/ai-pkgs.nix), so pkgs ? rea alone no longer selects the
          # adults. The reverse-engineering catalog is adult tooling; the
          # kids' sessions stay LLM-only.
          && lib.elem config.home.username [
            "nicky"
            "aeiuno"
          ]
        )
        {
          # REA (packages/rea): reverse-engineering toolkit (native binaries,
          # JS/Electron, .NET, websites, ...) served over stdio MCP. Only
          # registered for the adult accounts (nicky, aeiuno). Set
          # disabled = false to hide its large tool catalog from every
          # session.
          rea = {
            type = "local";
            command = [
              "${pkgs.rea}/bin/rea"
              "mcp"
            ];
            disabled = false;
          };
        }
    // optionalAttrs (config.browseros.enable or false) {
      # BrowserOS neo: agent-driven browser exposing a local MCP server
      # (claw-server) on :9010. Agents drive the real browser (with the
      # user's imported Chrome logins) over typed MCP tool calls.
      browseros-neo = {
        type = "remote";
        url = "http://127.0.0.1:9010/mcp";
        disabled = false;
      };
    }
    // optionalAttrs (config.libreofficeMcp.enable or false) {
      # LibreOffice MCP (packages/libreoffice-mcp): the extension serves
      # streamable HTTP from inside the running soffice process, so its
      # tools act on the document the user has open, not on a copy.
      # Upstream exposes /, /health (liveness only) and /mcp (the MCP
      # endpoint) on the configured port; /health is not MCP.
      #
      # Local-only, by design: the server binds IPv4 loopback (the
      # artifact pins Host=127.0.0.1) and upstream's tunnel support is
      # left off. The URL spells out 127.0.0.1 rather than "localhost"
      # because this host resolves localhost to ::1 first, which the
      # server does not listen on — the numeric address makes client and
      # socket agree without relying on Happy Eyeballs fallback.
      #
      # The generated cert has to reach Node-based MCP clients: the
      # extension serves TLS with a self-signed cert (SAN localhost +
      # 127.0.0.1, generated into ~/.config/libreoffice/mcp-certs on
      # first start, which also keeps browser-origin requests out — the
      # server sends Access-Control-Allow-Origin: *).
      # packages/libreoffice-mcp/home.nix exports it as
      # NODE_EXTRA_CA_CERTS, which is how opencode's Node fetch trusts
      # it. Without that variable the connection fails with a
      # self-signed certificate error, so a failed connection here
      # usually means: env var missing (app started outside the HM
      # session), LibreOffice closed, or the extension not loaded.
      #
      # The port comes from the same option that is patched into the
      # extension (libreofficeMcp.port), never a hardcoded 8765, so two
      # users on one host do not attach to each other's documents.
      libreoffice = {
        type = "remote";
        url = "https://127.0.0.1:${toString config.libreofficeMcp.port}/mcp";
        disabled = false;
      };
    };

  # pi's MCP file takes pi's shape, not opencode's: a stdio server carries one
  # `command` plus `args` (opencode puts everything in one command array), a
  # remote server's `{file:...}` credential interpolation becomes pi's
  # `!command` form (pi runs a leading "!" as a command and uses its stdout;
  # opencode substitutes the file contents inline), and `exposure` is pi-only.
  #
  # Exposure policy, per pi's docs/mcp.md "Control tool exposure":
  #   direct   — declared to the model like a built-in tool
  #   deferred — loaded by tool_search on demand, then called directly
  #   codemode — reachable only from codemode scripts (pi's default)
  # Everything is `deferred`, because `direct` costs its whole schema set on every
  # request — neo alone is 25 tools (~18k tokens by the server's own tools/list)
  # — and a task that never touches the browser should not pay for it.
  #
  # Exposure does NOT decide whether a server that is down at session start is
  # reachable later, contrary to what this comment claimed on 2026-12-09. Measure
  # it, don't reason from "a dropped connection reconnects on the next call"
  # (docs, "Diagnose connection problems"): that sentence covers a connection
  # that was established and then dropped. A connect that was *refused* is never
  # retried. Measured with a stub server (deferred, /tmp/fake_mcp.py, brought up
  # after pi started): tool_search returned nothing on the first call and nothing
  # on a second call 10s later, while the same stub was found immediately when it
  # was up before the session started. `direct` behaves the same, only louder.
  # The only recovery inside a live session is a manual `/mcp reconnect
  # browseros-neo` (or `/reload`).
  #
  # What actually removes the race is the endpoint being up before the client
  # connects: `browseros.autostart` (packages/browseros/home.nix) starts the
  # browser with the desktop session for exactly this reason. If the browser is
  # closed mid-day, the next session needs that one command.
  piMcpExposure = "deferred";

  piHeaderValue =
    value:
    let
      parts = builtins.match "(.*)[{]file:([^}]*)[}](.*)" value;
    in
    if parts == null then
      value
    else
      "!echo ${elemAt parts 0}\$(cat ${elemAt parts 1})${elemAt parts 2}";

  piMcpServer =
    entry:
    let
      # opencode stores the credential file inline ({file:...}); pi runs a
      # leading "!" as a command instead.
      headers = mapAttrs (_: piHeaderValue) (entry.headers or { });
    in
    {
      enabled = !(entry.disabled or false);
    }
    // (
      if entry ? command then
        {
          command = builtins.head entry.command;
          args = builtins.tail entry.command;
        }
      else
        { inherit (entry) url; } // optionalAttrs (entry ? headers) { inherit headers; }
    );

  piMcpServers = listToAttrs (
    map (serverName: {
      name = serverName;
      value = piMcpServer mcpServers.${serverName} // {
        exposure = piMcpExposure;
      };
    }) (attrNames mcpServers)
  );
in
{
  options.opencode = {
    enable = mkEnableOption "opencode provider/model config (keys read from the env file below)";
    envFile = mkOption {
      type = types.str;
      default = "/etc/secrets/opencode-keys.env";
      description = ''
        Path to the OPENAI_API_KEYS env file the per-provider key files are
        materialized from. Defaults to the system agenix path (NixOS). Standalone
        home-manager hosts with no system agenix (CachyOS) point this at an
        `age.secrets` path decrypted with the user key; see
        users/nicky/nicky-hm.nix.
      '';
    };
    proxyBaseURL = mkOption {
      type = types.str;
      default = proxyBaseURL;
      description = ''
        Base URL of the LiteLLM rank gateway this host's agents talk to: the
        `proxy` provider in opencode.json / models.json, the hermes `providers`
        entry, and the gateway settings of Freehand, Dial, Magpie and DeepSeek
        Harness.
        Default: the local proxy when this host runs one (server-nike and
        laptop-p16 on NixOS, http://127.0.0.1:4000/v1), the server-nike
        gateway over Tailscale everywhere else.
      '';
    };
  };

  config = mkIf config.opencode.enable {
    # Node toolchain (npx): the skills install flows documented in
    # packages/{orca,browseros,rea} are `npx skills add ...`, so npx stays on
    # PATH for every user with this module enabled. open-code-review
    # (ocr) is Alibaba's AI code-review CLI: it consumes the LLM providers
    # configured below (via `ocr config provider`, or delegation mode) — it is
    # not a provider itself (open-codereview.ai serves no LLM API; see
    # packages/open-code-review).
    # openspec (openspec.dev) is the spec-driven workflow CLI: `openspec init
    # --tools opencode` in a project writes .opencode/skills/openspec-* and
    # .opencode/commands/opsx-*.md, and `openspec update` refreshes them. It is
    # not an MCP server and not a provider, so it only needs to be on PATH.
    home.packages = [
      pkgs.nodejs
    ]
    # ++ lib.optional (pkgs ? open-code-review) pkgs.open-code-review  # disabled
    ++ lib.optional (pkgs ? openspec) pkgs.openspec;

    xdg.configFile."opencode/opencode.json" = {
      # opencode (and anything else that opens the file) replaces the store
      # symlink with a regular file, so a stale opencode.json.backup from an
      # earlier `-b backup` run made every later switch stop at
      # checkFilesChanged. force overwrites the file instead of backing it up:
      # this repo is the only writer, and a manual edit is discarded on purpose.
      force = true;
      text =
        let
          # Strip V1-only model fields (reasoning, attachment) that opencode V2
          # ignores, while keeping them in the source `providers` for pi.
          stripV1 =
            provider:
            if provider ? package then
              provider
              // {
                models = lib.mapAttrs (
                  _id: model:
                  removeAttrs model [
                    "reasoning"
                    "attachment"
                  ]
                ) provider.models;
              }
            else
              provider;
          baseConfig = {
            "$schema" = "https://opencode.ai/config.json";
            providers = lib.mapAttrs (_name: stripV1) providers;
            # System One decision tools come from Unsloth Studio only. The old
            # packages/laya MCP server (a separate streamable-HTTP endpoint on
            # port 8765) is gone with the package: Studio's Decision API serves
            # the same shape locally, so there is nothing else to register.
            # The custom zai/deepseek providers above shadow opencode's
            # built-in catalog entries with the same ids: Z.AI access is the
            # proxy's rank deployments (providers.proxy) or the direct zai
            # provider (the Coding Plan endpoint).
            # The Craft app servers (craftServers above) register on every host:
            # the apps are installed for all users (users/common-hm.nix) and run
            # locally with no GPU service or daemon behind them. Only the
            # inference-host servers stay gated.
            mcp = {
              servers = mcpServers;
            };
          };
        in
        (import ../lib).jsonFile (
          baseConfig
          // {
            # Default model: the LiteLLM rank gateway's 08-l-warrant-officer rank
            # (Qwen4-35B-A3B on the local fast lane :8082; the legacy swift-1.5-*
            # ids are what the Strata rows send). Same on every host.
            model = "proxy/08-l-warrant-officer";
          }
        );
    };

    # pi (pi-coding-agent): same provider set as opencode, generated from the
    # `providers` table above (see piProviders). A store symlink is safe here
    # because pi only reads models.json — its cache (models-store.json) and
    # settings.json live next to it and stay writable.
    home.file.".pi/agent/models.json".text = (import ../lib).jsonFile {
      "$schema" = "https://pi.dev/schemas/models.schema.json";
      providers = piProviders;
    };

    # pi reads MCP servers from its own file (~/.pi/agent/mcp.json, or
    # .pi/mcp.json in a trusted project): opencode.json's mcp.servers is
    # opencode's file and reaches opencode only, which is why every endpoint was
    # invisible to pi even though the entries existed. MCP itself is a built-in
    # extension in pi (since 0.99.0, "Added codemode, tool search, and MCP
    # support as built-in extensions"), so nothing has to be installed — only
    # this file. It is rendered from `mcpServers`, the same table opencode.json
    # is built from (see piMcpServers), so the two harnesses cannot drift apart.
    #
    # A store symlink (not an activation write) for the same reason as
    # models.json next door: this module is the only writer. pi's own writers are
    # `/mcp` and `pi mcp add`, and both default to the project file (`-l` /
    # .pi/mcp.json), so a declaratively managed global server only fails visibly
    # if someone tries to save it globally — the honest outcome.
    home.file.".pi/agent/mcp.json".text = (import ../lib).jsonFile {
      "$schema" = "https://pi.dev/schemas/mcp.schema.json";
      mcpServers = piMcpServers;
    };

    # disabled — Open Code Review's official OpenCode integration: native
    # ocr_review / ocr_health tools plus /ocr-review and /ocr-health slash
    # commands (plugins/open-code-review/opencode in alibaba/open-code-review,
    # pinned to the same release as the ocr CLI in home.packages above). opencode
    # auto-loads *.ts from the plugins/ directory; the file's SDK imports must
    # resolve from ~/.config/opencode/node_modules, which opencode does not
    # provide itself — hence the node_modules symlink (OpenCode 2.x needs
    # both @opencode-ai/plugin and @opencode/plugin; see
    # packages/open-code-review/plugin-deps.nix).
    # xdg.configFile."opencode/plugins/open-code-review.ts".source =
    #   lib.mkIf (pkgs ? open-code-ocr-plugin) "${pkgs.open-code-ocr-plugin}/plugin/open-code-review.ts";
    # xdg.configFile."opencode/node_modules".source =
    #   lib.mkIf (pkgs ? open-code-ocr-plugin) "${pkgs.open-code-ocr-plugin}/node_modules";

    # Materialize per-provider API key files from the decrypted provider-key env
    # file (OPENAI_API_KEYS JSON). Source resolution, first existing wins:
    #   1. config.opencode.envFile — an `age.secrets` path on standalone
    #      home-manager hosts (CachyOS), or the system path on NixOS.
    #   2. /etc/secrets/opencode-keys.env — the system agenix path (NixOS hosts).
    # Skipped silently when neither exists.
    # Bun standalone can't resolve bundled @opencode/ai providers via dynamic
    # import — it falls back to filesystem resolution. The binary adds
    # ~/.node_modules to module resolution paths AND looks at ~/@opencode/ for
    # scoped packages. Install @opencode/ai in both locations.
    # The Craft apps' MCP servers confine file access to ~/craft (read) and
    # ~/craft/out (write) — see craftWorkspace above. Those CLIs treat a missing
    # root as a startup error, not a silent no-op, so the folders must exist
    # before a session starts a server. Only the two roots are created here:
    # LightCraft's library/ and Craft Anything's craft-anything/ subfolders are
    # made by those CLIs on first use.
    home.activation.setupCraftWorkspace = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      export PATH="${pkgs.coreutils}/bin:$PATH"
      mkdir -p "${craftWorkspace}/out"
    '';

    home.activation.setupOpenCodeAIDeps = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      # Activation scripts run in a restricted environment; make sure PATH has
      # the tools this script needs.
      export PATH="${pkgs.coreutils}/bin:${pkgs.bun}/bin:$PATH"
      # One registry lookup for both roots: they install the same package.
      latest="$(${pkgs.curl}/bin/curl -fsS --max-time 10 https://registry.npmjs.org/@opencode/ai/latest 2>/dev/null | ${pkgs.jq}/bin/jq -r .version 2>/dev/null || true)"
      for dir in "${config.home.homeDirectory}/.node_modules" "${config.home.homeDirectory}/@opencode"; do
        ${pkgs.coreutils}/bin/mkdir -p "$dir"
        # --cwd must come after the subcommand: "bun --cwd <dir> install"
        # misparses "install" as a script name (bun 1.3).
        #
        # Install only when the registry's `latest` differs from what is on
        # disk. Running bun unconditionally re-resolved the dependency on every
        # activation, which cost a registry round trip each time — observed on
        # desktop-leto at 14:30 on 2026-12-08 holding two ESTAB connections to
        # 104.16.x.x:443 for over two minutes, blocking the whole
        # home-manager-nicky unit and with it the switch. The `|| true` there
        # swallowed failures but not a hang, and the installed version could
        # drift between activations of one flake revision.
        # Both the lookup and the install are bounded, and a failed lookup
        # leaves the installed copy alone, so an offline switch still works.
        installed="$(${pkgs.jq}/bin/jq -r .version "$dir/node_modules/@opencode/ai/package.json" 2>/dev/null || true)"
        if [ -n "$latest" ] && [ "$latest" != "$installed" ]; then
          ${pkgs.coreutils}/bin/echo "opencode/ai: $installed -> $latest"
          ${pkgs.coreutils}/bin/timeout 180 ${pkgs.bun}/bin/bun install --cwd "$dir" @opencode/ai 2>&1 || true
        fi
      done
    '';

    home.activation.setupOpenCodeKeys =
      lib.hm.dag.entryAfter [ "writeBoundary" "setupOpenCodeAIDeps" ]
        ''
          ${pkgs.python3}/bin/python3 - "${config.home.homeDirectory}" '${config.opencode.envFile}' '${builtins.toJSON keySource}' '${builtins.toJSON keyFileForEnv}' <<'PYEOF'
          import json, os, shlex, sys

          home = sys.argv[1]
          # expandvars so an agenix $XDG_RUNTIME_DIR/... path is resolved from the
          # activation environment rather than by bash before Python sees it.
          candidates = [os.path.expandvars(p) for p in (sys.argv[2], "/etc/secrets/opencode-keys.env") if p]
          envfile = next((p for p in candidates if p and os.path.exists(p)), None)
          keydir = os.path.join(home, ".config", "opencode", "keys")
          key_source = json.loads(sys.argv[3])
          key_var_files = json.loads(sys.argv[4])
          if envfile is None:
              print("opencode: no key source found (%s); skipping key setup" % ", ".join(candidates))
              sys.exit(0)
          try:
              with open(envfile) as fh:
                  _, _, payload = fh.read().partition("=")
              keys = json.loads(payload.strip())
          except Exception as exc:
              print(f"opencode: failed to parse {envfile}: {exc}; leaving existing keys untouched", file=sys.stderr)
              sys.exit(0)
          values = {}
          for var, urls in key_source.items():
              url_list = urls if isinstance(urls, list) else [urls]
              for url in url_list:
                  value = keys.get(url)
                  if value:
                      values[var] = value
                      break
              if var not in values:
                  print(f"opencode: no key for {var} in {envfile}; skipping")
          os.makedirs(keydir, mode=0o700, exist_ok=True)
          os.chmod(keydir, 0o700)
          for var, name in key_var_files.items():
              key = values.get(var)
              if not key:
                  continue
              path = os.path.join(keydir, name)
              fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
              # O_CREAT only applies the mode on creation; tighten existing files.
              os.fchmod(fd, 0o600)
              with os.fdopen(fd, "w") as out:
                  # No trailing newline: these files are read back through the
                  # file: interpolation used by provider apiKey values and MCP
                  # headers, and an `Authorization: Bearer` header would otherwise
                  # carry the newline in the token (a protocol error, or a silently
                  # invalid credential).
                  out.write(key)
              print(f"opencode: wrote {path}")
          # Other harnesses (hermes, freehand, dial, magpie, deepseek-harness) read
          # the same keys from these two 0600 files instead of re-deriving them.
          tool_values = dict(values)
          tool_values.setdefault("STRATA_API_KEY", "strata")
          meta_dir = os.path.join(home, ".config", "opencode")
          os.makedirs(meta_dir, mode=0o700, exist_ok=True)
          os.chmod(meta_dir, 0o700)
          json_path = os.path.join(meta_dir, "keys.json")
          fd = os.open(json_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
          os.fchmod(fd, 0o600)
          with os.fdopen(fd, "w", encoding="utf-8") as out:
              json.dump(tool_values, out, indent=2, sort_keys=True)
              out.write("\n")
          env_path = os.path.join(meta_dir, "keys.env")
          fd = os.open(env_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
          os.fchmod(fd, 0o600)
          with os.fdopen(fd, "w", encoding="utf-8") as out:
              for var in sorted(tool_values):
                  out.write(f"export {var}={shlex.quote(tool_values[var])}\n")
          print(f"opencode: wrote {json_path} and {env_path}")
          # Repair files the secret no longer supplies, and any left by an older
          # version of this script. Without this, a key whose URL was dropped from
          # the secret stays on disk with its trailing newline, and that newline
          # rides inside an `Authorization: Bearer {file:...}` header as a silently
          # invalid credential. (Exactly what happened to unsloth.key.)
          for entry in sorted(os.listdir(keydir)):
              path = os.path.join(keydir, entry)
              if os.path.islink(path) or not os.path.isfile(path):
                  continue
              try:
                  with open(path, encoding="utf-8") as fh:
                      current = fh.read()
                  stripped = current.rstrip()
                  if stripped == current:
                      continue
                  fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
                  os.fchmod(fd, 0o600)
                  with os.fdopen(fd, "w", encoding="utf-8") as out:
                      out.write(stripped)
                  print(f"opencode: normalized {path}")
              except OSError as exc:
                  print(f"opencode: could not normalize {path}: {exc}", file=sys.stderr)
          PYEOF
        '';

    # Hermes: write the full provider table (modern providers: dict) from the
    # shared Nix table, so every configured proxy rank/id and every direct
    # backend is available with its key_env. Existing unrelated providers and
    # plugins survive. Runs after herdr's integration install.
    home.activation.writeHermesConfig =
      lib.hm.dag.entryAfter [ "writeBoundary" "herdrIntegrations" "setupOpenCodeKeys" "writeHermesEnv" ]
        ''
          $DRY_RUN_CMD ${pkgs.python3}/bin/python3 - "$HOME" <<'PYEOF'
          import os, sys

          path = os.path.join(sys.argv[1], ".hermes", "config.yaml")
          if os.path.exists(path) and os.path.getsize(path) > 0:
              sys.exit(0)
          os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
          fd = os.open(path, os.O_WRONLY | os.O_CREAT, 0o600)
          os.fchmod(fd, 0o600)
          with os.fdopen(fd, "w") as out:
              out.write("model:\n  default: 08-l-warrant-officer\n  provider: proxy\n  base_url: ${config.opencode.proxyBaseURL}\nproviders: {}\ncustom_providers: []\n")
          print(f"hermes: created base config {path}")
          PYEOF
          if $DRY_RUN_CMD ${pkgs.yq}/bin/yq -e 'type == "object"' "$HOME/.hermes/config.yaml" >/dev/null 2>&1; then
            $DRY_RUN_CMD ${pkgs.yq}/bin/yq -y -i '
              .model = {"default": "08-l-warrant-officer", "provider": "proxy", "base_url": "${config.opencode.proxyBaseURL}"}
            ' "$HOME/.hermes/config.yaml"
            $DRY_RUN_CMD ${pkgs.yq}/bin/yq -y -i --argjson managed '${builtins.toJSON hermesNames}' '
              .custom_providers = ((.custom_providers // []) | map(select((.name // "") as $n | ($managed | index($n)) | not)))
            ' "$HOME/.hermes/config.yaml"
            $DRY_RUN_CMD ${pkgs.yq}/bin/yq -y -i --argjson providers '${builtins.toJSON hermesProviders}' '
              .providers = ((.providers // {}) * $providers)
            ' "$HOME/.hermes/config.yaml"
          else
            echo "hermes: config.yaml missing or not a mapping; skipping model override" >&2
          fi
        '';

    home.activation.writeHermesEnv = lib.hm.dag.entryAfter [ "writeBoundary" "setupOpenCodeKeys" ] ''
      $DRY_RUN_CMD ${pkgs.python3}/bin/python3 - "${config.home.homeDirectory}" <<'PYEOF'
      import json, os, sys

      home = sys.argv[1]
      keys_path = os.path.join(home, ".config", "opencode", "keys.json")
      env_path = os.path.join(home, ".hermes", ".env")
      wanted = [
          "LITELLM_MASTER_KEY",
          "ZAI_CODING_API_KEY",
          "KIMI_CODE_API_KEY",
          "DEEPSEEK_API_KEY",
          "CHEAPERINFERENCE_API_KEY",
          "UNSLOTH_API_KEY",
      ]
      try:
          with open(keys_path, encoding="utf-8") as fh:
              all_keys = json.load(fh)
      except FileNotFoundError:
          print(f"hermes: {keys_path} missing; skipping .env update")
          sys.exit(0)
      except Exception as exc:
          print(f"hermes: failed to parse {keys_path}: {exc}; leaving .env untouched", file=sys.stderr)
          sys.exit(0)
      values = {k: all_keys[k] for k in wanted if isinstance(all_keys, dict) and all_keys.get(k)}
      missing = sorted(set(wanted) - set(values))
      if missing:
          print(f"hermes: no secret key for {', '.join(missing)}; those vars not written")
      managed = set(wanted)
      kept = []
      try:
          with open(env_path, encoding="utf-8") as fh:
              kept = [l.rstrip("\n") for l in fh if l.strip() and l.split("=", 1)[0] not in managed]
      except FileNotFoundError:
          os.makedirs(os.path.dirname(env_path), mode=0o700, exist_ok=True)
      for var in sorted(values):
          kept.append(f"{var}={values[var]}")
      fd = os.open(env_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
      os.fchmod(fd, 0o600)
      with os.fdopen(fd, "w") as out:
          if kept:
              out.write("\n".join(kept) + "\n")
      print(f"hermes: wrote {len(values)} key var(s) to {env_path}")
      PYEOF
    '';

    # Freehand: route new sessions through the LiteLLM gateway and store every
    # provider key in its auth.json so the gateway key is available without a
    # shell environment variable.
    home.activation.writeFreehandConfig = lib.mkIf isAdultAIUser (
      lib.hm.dag.entryAfter [ "writeBoundary" "setupOpenCodeKeys" ] ''
        $DRY_RUN_CMD ${pkgs.python3}/bin/python3 - "${config.home.homeDirectory}" '${config.opencode.proxyBaseURL}' <<'PYEOF'
        import json, os, sys

        home = sys.argv[1]
        base_url = sys.argv[2]
        keys_path = os.path.join(home, ".config", "opencode", "keys.json")
        try:
            with open(keys_path, encoding="utf-8") as fh:
                keys = json.load(fh)
        except Exception as exc:
            print(f"freehand: cannot read {keys_path}: {exc}; skipping config")
            sys.exit(0)
        root = os.path.join(home, ".freehand")
        os.makedirs(root, mode=0o700, exist_ok=True)
        os.chmod(root, 0o700)
        cfg_path = os.path.join(root, "config.json")
        try:
            if os.path.exists(cfg_path):
                with open(cfg_path, encoding="utf-8") as fh:
                    cfg = json.load(fh)
                if not isinstance(cfg, dict):
                    raise ValueError("not a JSON object")
            else:
                cfg = {}
        except Exception as exc:
            print(f"freehand: cannot parse {cfg_path}: {exc}; leaving it untouched")
            sys.exit(0)
        cfg["gateway"] = {"api_base": base_url, "api_key_env": "LITELLM_MASTER_KEY"}
        cfg["model"] = "08-l-warrant-officer"
        cfg["provider"] = "openai-responses"
        fd = os.open(cfg_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(cfg, fh, indent=2)
            fh.write("\n")
        auth_path = os.path.join(root, "auth.json")
        try:
            if os.path.exists(auth_path):
                with open(auth_path, encoding="utf-8") as fh:
                    auth = json.load(fh)
                if not isinstance(auth, dict):
                    raise ValueError("not a JSON object")
            else:
                auth = {}
        except Exception as exc:
            print(f"freehand: cannot parse {auth_path}: {exc}; leaving it untouched")
            sys.exit(0)
        api_keys = auth.get("api_keys") if isinstance(auth.get("api_keys"), dict) else {}
        api_keys.update({k: v for k, v in keys.items() if isinstance(v, str)})
        auth["api_keys"] = api_keys
        fd = os.open(auth_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(auth, fh, indent=2)
            fh.write("\n")
        print(f"freehand: wrote {cfg_path} and {auth_path}")
        PYEOF
      ''
    );

    # Dial: route new sessions through the LiteLLM gateway. The master key is
    # read from LITELLM_MASTER_KEY (exported by ~/.config/opencode/keys.env).
    home.activation.writeDialConfig = lib.mkIf isAdultAIUser (
      lib.hm.dag.entryAfter [ "writeBoundary" "setupOpenCodeKeys" ] ''
        $DRY_RUN_CMD ${pkgs.dial}/bin/dial config set model 08-l-warrant-officer
        $DRY_RUN_CMD ${pkgs.dial}/bin/dial config set 'providers.litellm' '{ base_url = "${config.opencode.proxyBaseURL}", api_key_env = "LITELLM_MASTER_KEY", protocol = "chat-completions"${
          optionalString (!(hn == "laptop-p16" || hn == "server-nike")) ", allow_insecure = true"
        } }'
        $DRY_RUN_CMD ${pkgs.dial}/bin/dial config set provider litellm
      ''
    );

    # Magpie: store the shared provider table and its keys in providers.json
    # (Magpie never reads keys from the environment).
    home.activation.writeMagpieConfig = lib.mkIf isAdultAIUser (
      lib.hm.dag.entryAfter [ "writeBoundary" "setupOpenCodeKeys" ] ''
        $DRY_RUN_CMD ${pkgs.python3}/bin/python3 - "${config.home.homeDirectory}" '${builtins.toJSON magpieProviders}' <<'PYEOF'
        import json, os, sys

        home = sys.argv[1]
        specs = json.loads(sys.argv[2])
        keys_path = os.path.join(home, ".config", "opencode", "keys.json")
        try:
            with open(keys_path, encoding="utf-8") as fh:
                keys = json.load(fh)
        except FileNotFoundError:
            print(f"magpie: {keys_path} missing; skipping providers.json")
            sys.exit(0)
        except Exception as exc:
            print(f"magpie: failed to parse {keys_path}: {exc}; skipping providers.json", file=sys.stderr)
            sys.exit(0)
        cfg_dir = os.path.join(home, ".config", "magpie")
        os.makedirs(cfg_dir, mode=0o700, exist_ok=True)
        path = os.path.join(cfg_dir, "providers.json")
        try:
            if os.path.exists(path):
                with open(path, encoding="utf-8") as fh:
                    data = json.load(fh)
                if not isinstance(data, dict):
                    raise ValueError("not a JSON object")
            else:
                data = {}
        except Exception as exc:
            print(f"magpie: cannot parse {path}: {exc}; leaving it untouched")
            sys.exit(0)
        providers = data.get("providers") if isinstance(data.get("providers"), list) else []
        by_id = {p.get("id"): i for i, p in enumerate(providers) if isinstance(p, dict)}
        for spec in specs:
            spec = dict(spec)
            key_env = spec.pop("keyEnv", None)
            literal_key = spec.pop("literalKey", None)
            entry = {k: v for k, v in spec.items() if v is not None}
            if key_env is not None:
                key = keys.get(key_env)
                if not key:
                    print(f"magpie: missing key for {spec.get('id')} ({key_env}); skipping provider")
                    continue
                entry["key"] = key
            elif literal_key is not None:
                entry["key"] = literal_key
            existing = providers[by_id[spec["id"]]] if spec["id"] in by_id else {}
            merged = dict(existing)
            merged.update(entry)
            if spec["id"] in by_id:
                providers[by_id[spec["id"]]] = merged
            else:
                by_id[spec["id"]] = len(providers)
                providers.append(merged)
        data["providers"] = providers
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(data, fh, indent=2)
            fh.write("\n")
        print(f"magpie: wrote {path} ({len(specs)} providers)")
        PYEOF
      ''
    );

    # DeepSeek Harness: provider rows in the home patch apply to every profile;
    # keys go into ~/.dsh/.env, which DSH loads into the credential environment.
    home.file.".dsh/cordis.patch.yml" = lib.mkIf isAdultAIUser {
      force = true;
      text = (import ../lib).jsonFile dshPatch;
    };
    home.activation.writeDshEnv = lib.mkIf isAdultAIUser (
      lib.hm.dag.entryAfter [ "writeBoundary" "setupOpenCodeKeys" ] ''
        $DRY_RUN_CMD ${pkgs.python3}/bin/python3 - "${config.home.homeDirectory}" <<'PYEOF'
        import json, os, sys

        home = sys.argv[1]
        keys_path = os.path.join(home, ".config", "opencode", "keys.json")
        dsh_dir = os.path.join(home, ".dsh")
        env_path = os.path.join(dsh_dir, ".env")
        os.makedirs(dsh_dir, mode=0o700, exist_ok=True)
        os.chmod(dsh_dir, 0o700)
        try:
            with open(keys_path, encoding="utf-8") as fh:
                all_keys = json.load(fh)
        except FileNotFoundError:
            print(f"dsh: {keys_path} missing; skipping .env update")
            sys.exit(0)
        except Exception as exc:
            print(f"dsh: failed to parse {keys_path}: {exc}; leaving .env untouched", file=sys.stderr)
            sys.exit(0)
        values = {k: v for k, v in all_keys.items() if isinstance(v, str) and v}
        managed = set(values)
        kept = []
        try:
            with open(env_path, encoding="utf-8") as fh:
                kept = [l.rstrip("\n") for l in fh if l.strip() and l.split("=", 1)[0] not in managed]
        except FileNotFoundError:
            pass
        for var in sorted(values):
            kept.append(f"{var}={values[var]}")
        fd = os.open(env_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w") as out:
            if kept:
                out.write("\n".join(kept) + "\n")
        print(f"dsh: wrote {len(values)} key var(s) to {env_path}")
        PYEOF
      ''
    );

    # pi rewrites ~/.pi/agent/settings.json from its TUI, so that file cannot be
    # a store symlink. Repair stale defaultModel values this repo shipped: the
    # old direct-provider ids are gone, and the new default is the LiteLLM
    # rank gateway's 08-l-warrant-officer rank. Any other value — including one chosen
    # later in the TUI — is left untouched.
    home.activation.piSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      ${pkgs.python3}/bin/python3 - "${config.home.homeDirectory}" <<'PYEOF'
      import json, os, sys

      path = os.path.join(sys.argv[1], ".pi", "agent", "settings.json")
      try:
          with open(path, encoding="utf-8") as fh:
              settings = json.load(fh)
      except FileNotFoundError:
          sys.exit(0)
      except Exception as exc:
          print(f"pi: cannot parse {path}: {exc}; leaving it untouched", file=sys.stderr)
          sys.exit(0)
      stale = {
          "deepseek-v4-flash": "proxy/08-l-warrant-officer",
          "unsloth-studio/unsloth/Qwen3.6-35B-A3B-MTP-GGUF": "proxy/08-l-warrant-officer",
          "strata-local/swift-1.5-iq3_xxs": "proxy/08-l-warrant-officer",
      }
      current = settings.get("defaultModel")
      if current not in stale:
          sys.exit(0)
      settings["defaultModel"] = stale[current]
      fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
      os.fchmod(fd, 0o600)
      with os.fdopen(fd, "w", encoding="utf-8") as fh:
          json.dump(settings, fh, indent=2)
          fh.write("\n")
      print(f"pi: repaired stale defaultModel in {path}")
      PYEOF
    '';
  };
}
