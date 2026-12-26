# LiteLLM proxy — the rank gateway in front of every LLM backend.
#
# One OpenAI-compatible endpoint (port 4000) for opencode, pi and any other
# agent client: server-nike and laptop-p16 each use their own instance on
# loopback (http://127.0.0.1:4000/v1). laptop-p16 delegates every model to
# server-nike first (see delegateProxyBaseURL) and falls back to its local
# deployments when server-nike is unreachable, so server-nike is where the
# global spend log and latency metrics live. Every other host reaches the
# server-nike instance over Tailscale (http://server-nike:4000/v1). server-nike
# hosts the proxy next to the resident Strata engine: two Strata instances, one
# per host, both serving NemoChonk GSQ-RCO-IQ3_S since 2026-12-25 (the rows
# send the legacy rank ids swift-1.5-*, which Strata accepts as non-catalog
# ids — see "Local model policy" in docs/litellm-proxy-design.md).
# Three classes of model name:
#   - the rank ladder of docs/ai-ranks.md. Every model of every ranked provider
#     — Z.ai Coding Plan, Kimi Code (legacy Allegretto plan), DeepSeek API —
#     plus the two local models (NemoChonk on Strata,
#     Nemotron on Studio) holds a rank slot, so a model swap never needs a
#     client-config change;
#   - one explicit name per ranked model, spelled exactly like the upstream id
#     (k3.1-pro, glm-5.3-flash, deepseek-flash, ...), for
#     callers that want the model itself rather than a rank;
#   - the unranked pay-as-you-go pool: CheaperInference only (the ladder does
#     not cover its OpenAI/Anthropic models) plus glm-5.3-payg, the cash twin
#     of the Coding Plan's glm-5.3.
# The design, and the doc-grounded reason for every knob, lives in
# docs/litellm-proxy-design.md.
#
# Secrets: the proxy's master key and all backend keys are entries in the
# existing OPENAI_API_KEYS agenix secret (/etc/secrets/opencode-keys.env,
# see services/secrets.nix). The PostgreSQL role password is the separate
# litellm-db-password secret. litellm-proxy-env.service derives
# /run/litellm-proxy.env (LITELLM_* variables + DATABASE_URL) from both at
# every start, so a rotation is picked up without rebuilding. The same master
# key entry is what opencode's setupOpenCodeKeys materializes as
# ~/.config/opencode/keys/litellm-proxy.key, so client and gateway always
# agree.
#
# Deploy: enabled on server-nike (hosts/server-nike/server-nike.nix) and on
# laptop-p16 (hosts/laptop-p16/laptop-p16.nix), same config on both: each
# instance's loopback rows point at the Strata / Unsloth Studio engines
# running on its own host. The host firewall exposes tcp 4000 to the private
# ranges (LAN + tailnet) via lib.privateNetRules.

{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.litellm-proxy;

  # LiteLLM's Python Prisma client is generated from the schema shipped in
  # pkgs.litellm. nixpkgs does not run `prisma generate`, so do it at build time
  # in a writable copy of the prisma Python package. The generated package is
  # put first on PYTHONPATH by the proxy service.
  prismaPython =
    pkgs.runCommand "litellm-prisma-python"
      {
        nativeBuildInputs = [
          pkgs.nodejs
          pkgs.openssl
          pkgs.prisma_6
          pkgs.python3Packages.prisma
        ];
      }
      ''
        mkdir -p $out
        cp -a ${pkgs.python3Packages.prisma}/lib/python3.13/site-packages/prisma $out/prisma
        chmod -R u+w $out/prisma
        cp ${pkgs.litellm}/lib/python3.13/site-packages/litellm/proxy/schema.prisma ./schema.prisma
        export PYTHONPATH=$out
        export PRISMA_PY_DEBUG_GENERATOR=1
        export PATH=${pkgs.prisma_6}/bin:${pkgs.python3Packages.prisma}/bin:${pkgs.nodejs}/bin:$PATH
        prisma generate --schema ./schema.prisma
        rm -f $out/prisma/generator/debug-*.json
        find $out/prisma -name __pycache__ -type d -prune -exec rm -rf {} +
      '';

  # Read-only Prisma CLI cache for LiteLLM's runtime `prisma db push` and
  # `prisma migrate diff` calls. All engines are supplied via environment
  # variables, so the CLI never downloads or writes into its package tree.
  prismaCli = pkgs.runCommand "litellm-prisma-cli" { } ''
    mkdir -p $out/cache/node_modules
    ln -s ${pkgs.prisma_6}/lib/prisma/packages $out/packages
    ln -s $out/packages/cli $out/cache/node_modules/prisma
    echo '{"name":"prisma-binaries","version":"1.0.0","private":true,"main":"node_modules/prisma/build/index.js"}' > $out/cache/package.json
  '';

  # LiteLLM's packaged UI is read-only in the Nix store, and its own
  # copytree preserves that mode, so the extensionless route restructure
  # (`login.html` -> `login/index.html`) is skipped. Build a writable,
  # pre-restructured copy once and point LITELLM_UI_PATH at it.
  prepareUi = pkgs.writeShellScript "litellm-prepare-ui" ''
    set -euo pipefail

    UI=/var/lib/litellm/ui
    SRC=${pkgs.litellm}/lib/python3.13/site-packages/litellm/proxy/_experimental/out

    if [ -f "$UI/.litellm_ui_ready" ] && [ "$(cat "$UI/.litellm_source" 2>/dev/null || true)" = "$SRC" ]; then
      exit 0
    fi

    rm -rf "$UI"
    mkdir -p "$UI"
    cp -a "$SRC"/. "$UI"/
    chmod -R u+w "$UI"

    find "$UI" -type f -name '*.html' ! -name 'index.html' \
      ! -path "$UI/_next/*" ! -path "$UI/litellm-asset-prefix/*" -print0 |
      while IFS= read -r -d "" f; do
        d="''${f%.html}"
        mkdir -p "$d"
        mv "$f" "$d/index.html"
      done

    printf '%s\n' "$SRC" > "$UI/.litellm_source"
    touch "$UI/.litellm_ui_ready"
  '';

  # Derives /run/litellm-proxy.env from the shared opencode-keys secret plus
  # the LiteLLM database password. Runs as root (systemd oneshot); the target
  # is 0600 root so only the proxy service can read the backend keys.
  # systemd's EnvironmentFile= exports every var, and LiteLLM resolves
  # `os.environ/VAR` in config.yaml.
  deriveKeysEnv = ''
    import json, os, sys

    SRC = "/etc/secrets/opencode-keys.env"
    DST = "/run/litellm-proxy.env"
    DB_PW_FILE = "/run/agenix/litellm-db-password"

    # env var -> base URL under which the key is stored in the secret
    # (the secret maps base URLs to keys; see secrets-README.md).
    # LITELLM_UNSLOTH_API_KEY backs 04-l-sergeant's order-2 tier (Studio Nemotron),
    # used only when the resident Strata engine cannot answer.
    mapping = {
        # Local services try hostname first, loopback as fallback.
        # This keeps the proxy working regardless of which URL the secret
        # file was encrypted with (server-nike vs 127.0.0.1).
        "LITELLM_MASTER_KEY": ["http://server-nike:4000/v1", "http://127.0.0.1:4000/v1"],
        "LITELLM_UNSLOTH_API_KEY": ["http://server-nike:8888/v1", "http://127.0.0.1:8888/v1"],
        "LITELLM_DEEPSEEK_API_KEY": "https://api.deepseek.com",
        "LITELLM_ZAI_API_KEY": "https://api.z.ai/api/paas/v4/",
        "LITELLM_KIMI_API_KEY": "https://api.kimi.com/coding/v1",
        "LITELLM_CHEAPERINFERENCE_API_KEY": "https://api.cheaperinference.com/v1",
    }

    with open(SRC) as fh:
        _, _, payload = fh.read().partition("=")
    keys = json.loads(payload.strip())

    missing = []
    lines = []
    for var, urls in mapping.items():
        # Support both single URL (str) and priority list (list of str)
        urlList = urls if isinstance(urls, list) else [urls]
        found = False
        for url in urlList:
            value = keys.get(url)
            if value:
                lines.append(f"{var}={value}")
                found = True
                break
        if not found:
            missing.append(var)
            print(f"litellm-proxy: no key for {urlList[0]} in {SRC}; {var} unset", file=sys.stderr)

    if missing:
        print(f"litellm-proxy: refusing to start with missing keys: {', '.join(missing)}", file=sys.stderr)
        sys.exit(1)

    try:
        with open(DB_PW_FILE) as fh:
            db_pw = fh.read().strip()
    except FileNotFoundError:
        print(f"litellm-proxy: {DB_PW_FILE} is missing - is agenix activated?", file=sys.stderr)
        sys.exit(1)
    if not db_pw:
        print(f"litellm-proxy: {DB_PW_FILE} is empty", file=sys.stderr)
        sys.exit(1)
    lines.append(
        f"DATABASE_URL=postgresql://litellm:{db_pw}@127.0.0.1:5432/litellm"
    )

    fd = os.open(DST, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as out:
        out.write("\n".join(lines) + "\n")
    print(f"litellm-proxy: wrote {DST} ({len(lines)} keys)")
  '';

  # The proxy configuration. Rationale for every section:
  # docs/litellm-proxy-design.md ("The configuration" + doc references).
  # The loopback row is this host's own engine, so its weight and model id
  # follow the host, not the file. Since 2026-12-25 both instances serve the
  # SAME resident model, NemoChonk GSQ-RCO-IQ3_S (run.json model_name
  # nemochonk-gsq-rco-iq3_s; measured 2026-12-26 on server-nike: prefill
  # 557 tok/s, decode 9.4 tok/s). The swift-1.5-* ids are legacy rank names;
  # Strata accepts any non-catalog id, so the rows still reach the resident
  # engine (docs/ai-ranks.md, "Local models"). CachyOS is the same machine
  # as laptop-p16 (packages/litellm-proxy/home.nix), so its rows keep the
  # p16 id and weight.
  localStrataWeight = if config.networking.hostName == "laptop-p16" then "35" else "65";
  localStrataModel =
    if config.networking.hostName == "laptop-p16" then "swift-1.5-iq3_xxs" else "swift-1.5-iq3_s";

  proxyConfig = ''
    # =============================================================================
    # LiteLLM proxy — rank gateway (server-nike:4000)
    #
    # - One model_name = one rank in one locality class, or one explicit model
    #   id of a ranked model. Names are <rank-number>-<l|r>-<rank>[-v]. Same-named
    #   deployments are ordered by litellm_params.order (lower = tried first)
    #   inside one class: subscription -> pay-per-token for -r- names, primary
    #   local engine -> fallback engine for -l- names. No fallback crosses the
    #   local/remote boundary; cross-rank fallbacks stay in the free local stack.
    # - A 429 puts a deployment on a 5s cooldown immediately and promotes the
    #   next order tier mid-retry, so a quota-exhausted subscription costs at
    #   most one probe per cycle.
    # - Local and subscription deployments are explicitly zero-cost:
    #   spend tracking still logs tokens/latency/model_group, and budget checks
    #   treat quota as free (it is: hardware + subscriptions). The DeepSeek rows
    #   behind 12-r-captain / 13-r-captain-commandant / 14-r-major are priced by the cost map;
    #   CheaperInference rows are pinned to zero with a TODO.
    # - Keys: os.environ/LITELLM_* (exported by EnvironmentFile from the shared
    #   agenix secret; see services/litellm-proxy.nix).
    # =============================================================================

    model_list:

      # ===========================================================================
      # RANK LADDER
      #
      # Every model of the ranked providers — Z.ai Coding Plan, Kimi Code (legacy
      # Allegretto plan), DeepSeek API — plus the two local models (NemoChonk on
      # Strata, Nemotron on Studio) holds a rank slot;
      # docs/ai-ranks.md carries the mapping and its evidence. Two rules govern
      # the ladder:
      #   - Intra-rank deployment order (litellm_params.order, lowest first)
      #     stays inside the name's locality class: subscription quota ->
      #     pay-per-token API for -r- names; primary local engine -> fallback
      #     engine for -l- names. No rank name and no fallback edge crosses the
      #     local/remote boundary.
      #   - Anything paid is an explicit selection: no cross-rank fallback in or
      #     out of a paid rank (auto-escalation of cost is worse than a visible
      #     error). The auto cascade stays inside the free local stack.
      #
      # Plain ranks are text-only by contract even when their model is
      # multimodal; the vision slot is the -v sibling, and every deployment
      # behind a -v name is itself image-capable.
      # ===========================================================================

      # ---------------------------------------------------------------------------
      # Standing stack (local): the auto-fallback ladder
      #
      # Since 2026-12-26 server-nike runs TWO Strata instances of the same
      # resident model (NemoChonk GSQ-RCO-IQ3_S), one per GPU:
      # 127.0.0.1:8080 (GPU0, strata.service) and 127.0.0.1:8082 (GPU1,
      # strata-2.service). Every rank that uses Strata carries the pair as
      # two same-order deployments, one per port; least-busy spreads the
      # load (measured 72-73 tok/s aggregate across the pair, ~2x one
      # instance). laptop-p16 (one Tailscale hop, in repair since
      # 2026-12-*) keeps its commented peer rows below.
      # The rows keep the legacy swift-1.5-* ids (Strata accepts
      # non-catalog ids).
      # No hugepage pool: NemoChonk pins its host-RAM experts with
      # cudaHostAlloc (docs/ai-ranks.md, "Local models").
      # Timeouts on every local row: a compaction summarize request prefills
      # the whole opencode compaction window (~131k tokens, ~200 s at the
      # measured 557 tok/s; the full served window 262k took 463 s) before
      # its first token, so stream_timeout 180 timed it out (opencode.log
      # 2026-12-22/23). 1800 s first-token, 3600 s whole-request: at the
      # measured 9.4 tok/s decode, 3600 s still bounds a runaway answer to
      # about 34k tokens while letting a long summary finish.
      # LiteLLM has NO cross-model_name deployment reference: a model_name cannot
      # "use" another model_name's deployments. So every rank that uses Strata
      # carries the instance pair itself — two same-order deployments, one per
      # instance, each max_parallel_requests: 1. The router picks with
      # least-busy (see router_settings): the engine with fewer in-flight
      # requests wins, which is what keeps an idle instance working while the
      # other is saturated. The rows still carry `weight:` for provenance
      # only (65 was the server-nike share of the old nike/p16 lottery;
      # both nike instances carry it now) — least-busy ignores weights, so
      # the old weighted lottery is not what runs. A failure on one instance
      # promotes the other mid-retry, and only when both fail does the rank's
      # fallback chain fire.
      #
      # Keys: both engines accept the literal `strata` key (the STRATA_API_KEY
      # default). Verified 2026-12-01 on laptop-p16 over loopback and over the
      # tailnet address: /v1/models answers 401 without a key and 200 with it.
      # Any rotation goes through the shared keys secret + derive-keys-env.py,
      # not this file.
      #
      # Timeouts: for streaming requests litellm 1.86.0 replaces `timeout`
      # with `stream_timeout` as the httpx read timeout (router.py
      # _get_timeout), so it caps the silence between ANY two chunks of the
      # stream, not just the first-token wait. The Strata rows use 180: the
      # budget must cover the engine's lazy load (~130 s after an idle
      # unload) plus margin.
      # ---------------------------------------------------------------------------

      # 04-l-sergeant (OR-4) — fast executor. Local first: the Strata instance
      # pair at order 1 (server-nike's two instances on 8080/8082;
      # laptop-p16 commented while in repair), Unsloth Studio fallback
      # only when Strata is absent (order 2, costs a model load).
      #
      # reasoning_effort: low — the fast-executor tier buys speed with a small
      # accuracy loss on purpose. An unpinned rank would run Strata's engine
      # default (high for NemoChonk); `low` is the step down from there.
      # Evidence for the dial on the RESIDENT NemoChonk (live probe 2026-12-26
      # against 127.0.0.1:8080, GSQ-RCO-IQ3_S, the card's sampling, 8 questions
      # with calculator-verified answers x low/high/max x 1-2 samples):
      # 36/36 correct at EVERY level - low, high and max answer identically on
      # anything the model can do, including intuition traps (1/7 conditional
      # probability); thinking scales ~1x/1.8x/2.6x (low/high/max), which at
      # the measured 9.4 tok/s decode is pure latency on solvable tasks.
      # Deeper effort is one request parameter away: a client that sends its
      # own reasoning_effort overrides the row (see "Precedence" in
      # docs/ai-ranks.md). Policy: docs/ai-ranks.md, "Reasoning effort and
      # thinking budget".
      - model_name: "04-l-sergeant"
        litellm_params:
          model: openai/${localStrataModel}
          api_base: http://127.0.0.1:8080/v1        # server-nike (loopback)
          weight: ${localStrataWeight}
          api_key: strata            # loopback Strata runs with no key set
          temperature: 0.1        # determinism; the card's thinking recipe is 1.0
          reasoning_effort: low            # fast-executor tier; Strata defaults to high
          reasoning_budget_tokens: 4096    # hard cap; the level is only an instruction
          allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
          order: 1
          timeout: 3600
          stream_timeout: 1800     # first-token budget covers the compaction-window prefill
          num_retries: 1          # local: one retry, then move on
          max_parallel_requests: 1
        model_info:
          id: 04-l-sergeant-swift1.5-nike
          max_input_tokens: 262144
          input_cost_per_token: 0
          output_cost_per_token: 0
      # Second server-nike instance (strata-2, GPU1, port 8082): same model,
      # same tier. Added 2026-12-26 with the dual-instance layout (measured
      # 72-73 tok/s aggregate across the pair); least-busy spreads the rank's
      # requests over both, one slot per engine.
      - model_name: "04-l-sergeant"
        litellm_params:
          model: openai/${localStrataModel}
          api_base: http://127.0.0.1:8082/v1        # server-nike instance 2 (loopback)
          weight: ${localStrataWeight}
          api_key: strata            # same STRATA_API_KEY as the 8080 instance
          temperature: 0.1        # determinism; the card's thinking recipe is 1.0
          reasoning_effort: low            # fast-executor tier; Strata defaults to high
          reasoning_budget_tokens: 4096    # hard cap; the level is only an instruction
          allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
          order: 1
          timeout: 3600
          stream_timeout: 1800     # first-token budget covers the compaction-window prefill
          num_retries: 1          # local: one retry, then move on
          max_parallel_requests: 1
        model_info:
          id: 04-l-sergeant-swift1.5-nike-2
          max_input_tokens: 262144
          input_cost_per_token: 0
          output_cost_per_token: 0
      # laptop-p16 is offline (in repair), so its peer rows are commented out
      # until the host is back — it will not answer any request meanwhile.
      # Restore this block when laptop-p16 returns:
      # - model_name: "04-l-sergeant"
      #   litellm_params:
      #     model: openai/swift-1.5-iq3_xxs
      #     api_base: http://laptop-p16:8080/v1  # laptop-p16
      #     cooldown_time: 300        # fail once, then park the peer for 5 min (no per-request probe)
      #     weight: 35
      #     api_key: strata            # both engines accept the strata key
      #     temperature: 0.1        # determinism; the card's thinking recipe is 1.0
      #     reasoning_effort: low            # same tier, same dial (see the rank comment)
      #     reasoning_budget_tokens: 4096    # hard cap; the level is only an instruction
      #     allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
      #     order: 1
      #     timeout: 3600
      #     stream_timeout: 1800
      #     num_retries: 1          # local: one retry, then move on
      #     max_parallel_requests: 1
      #   model_info:
      #     id: 04-l-sergeant-swift1.5-p16
      #     max_input_tokens: 262144
      #     input_cost_per_token: 0
      #     output_cost_per_token: 0
      - model_name: "04-l-sergeant"
        litellm_params:
          model: openai/unsloth/NVIDIA-Nemotron-3.5-Bolt-E4B-GGUF
          api_base: http://127.0.0.1:8888/v1
          api_key: os.environ/LITELLM_UNSLOTH_API_KEY
          temperature: 0.1        # deterministic execution
          order: 2
          timeout: 120
          stream_timeout: 30      # fast model: abort early, retry/fail fast
          num_retries: 1
        model_info:
          id: 04-l-sergeant-studio
          max_input_tokens: 128256
          supports_vision: false  # text rank
          input_cost_per_token: 0
          output_cost_per_token: 0

      # 08-l-warrant-officer (OR-8) — local Strata (NemoChonk). No cloud
      # deployment: Hetzner Inference was retired from this ladder (2026-12-16).
      # reasoning_effort: low on the two Strata rows: the 2026-12-26 NemoChonk
      # probe (docs/ai-ranks.md, "Reasoning effort and thinking budget") shows
      # every level answering identically on solvable tasks at ~1x/1.8x/2.6x
      # the thinking, so depth here costs latency, nothing else.
      # Policy and the budget caveat: docs/ai-ranks.md, "Reasoning effort and
      # thinking budget".
      - model_name: "08-l-warrant-officer"
        litellm_params:
          model: openai/${localStrataModel}
          api_base: http://127.0.0.1:8080/v1        # server-nike (loopback)
          weight: ${localStrataWeight}
          api_key: strata            # loopback Strata runs with no key set
          reasoning_effort: low           # fallback tier: speed over depth
          reasoning_budget_tokens: 8192   # hard cap; the level is only an instruction
          allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
          order: 2
          timeout: 3600
          stream_timeout: 1800
          num_retries: 1
          max_parallel_requests: 1
        model_info:
          id: 08-l-warrant-officer-strata-nike
          max_input_tokens: 262144
          supports_vision: false  # text rank: contract, not capability — the
                                  # model does see images (live GET /v1/models:
                                  # input_modalities text+image); images are
                                  # addressed to 08-l-warrant-officer-v
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "08-l-warrant-officer"
        litellm_params:
          model: openai/${localStrataModel}
          api_base: http://127.0.0.1:8082/v1        # server-nike instance 2 (loopback)
          weight: ${localStrataWeight}
          api_key: strata
          reasoning_effort: low           # fallback tier: speed over depth
          reasoning_budget_tokens: 8192   # hard cap; the level is only an instruction
          allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
          order: 2
          timeout: 3600
          stream_timeout: 1800
          num_retries: 1
          max_parallel_requests: 1
        model_info:
          id: 08-l-warrant-officer-strata-nike-2
          max_input_tokens: 262144
          supports_vision: false  # text rank, second nike instance
          input_cost_per_token: 0
          output_cost_per_token: 0
      # - model_name: "08-l-warrant-officer"
      #   litellm_params:
      #     model: openai/swift-1.5-iq3_xxs
      #     api_base: http://laptop-p16:8080/v1  # laptop-p16
      #     cooldown_time: 300        # fail once, then park the peer for 5 min (no per-request probe)
      #     weight: 35
      #     api_key: strata            # both engines accept the strata key
      #     reasoning_effort: low           # fallback tier: speed over depth
      #     reasoning_budget_tokens: 8192   # hard cap; the level is only an instruction
      #     allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
      #     order: 2
      #     timeout: 3600
      #     stream_timeout: 1800
      #     num_retries: 1
      #     max_parallel_requests: 1
      #   model_info:
      #     id: 08-l-warrant-officer-strata-p16
      #     max_input_tokens: 262144
      #     supports_vision: false  # text rank; images route via 08-l-warrant-officer-v
      #     input_cost_per_token: 0
      #     output_cost_per_token: 0

      # 08-l-warrant-officer-v — the local Strata NemoChonk deployment (the
      # -v suffix exposes the vision slot, keeping the text rank text-only).
      - model_name: "08-l-warrant-officer-v"
        litellm_params:
          model: openai/${localStrataModel}
          api_base: http://127.0.0.1:8080/v1        # server-nike (loopback)
          weight: ${localStrataWeight}
          api_key: strata            # loopback Strata runs with no key set
          reasoning_effort: low           # fallback tier: speed over depth
          reasoning_budget_tokens: 8192   # hard cap; the level is only an instruction
          allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
          order: 2
          timeout: 3600
          stream_timeout: 1800
          num_retries: 1
          max_parallel_requests: 1
        model_info:
          id: 08-l-warrant-officer-v-strata-nike
          max_input_tokens: 262144
          supports_vision: true    # verified: live GET /v1/models reports
                                   # input_modalities text+image, and the same
                                   # weights served the 11-l-lieutenant-v pixel tests
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "08-l-warrant-officer-v"
        litellm_params:
          model: openai/${localStrataModel}
          api_base: http://127.0.0.1:8082/v1        # server-nike instance 2 (loopback)
          weight: ${localStrataWeight}
          api_key: strata
          reasoning_effort: low           # fallback tier: speed over depth
          reasoning_budget_tokens: 8192   # hard cap; the level is only an instruction
          allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
          order: 2
          timeout: 3600
          stream_timeout: 1800
          num_retries: 1
          max_parallel_requests: 1
        model_info:
          id: 08-l-warrant-officer-v-strata-nike-2
          max_input_tokens: 262144
          supports_vision: true    # instance 2 runs the same --vision config
          input_cost_per_token: 0
          output_cost_per_token: 0
      # - model_name: "08-l-warrant-officer-v"
      #   litellm_params:
      #     model: openai/swift-1.5-iq3_xxs
      #     api_base: http://laptop-p16:8080/v1  # laptop-p16
      #     cooldown_time: 300        # fail once, then park the peer for 5 min (no per-request probe)
      #     weight: 35
      #     api_key: strata            # both engines accept the strata key
      #     reasoning_effort: low           # fallback tier: speed over depth
      #     reasoning_budget_tokens: 8192   # hard cap; the level is only an instruction
      #     allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
      #     order: 2
      #     timeout: 3600
      #     stream_timeout: 1800
      #     num_retries: 1
      #     max_parallel_requests: 1
      #   model_info:
      #     id: 08-l-warrant-officer-v-strata-p16
      #     max_input_tokens: 262144
      #     supports_vision: true    # same model as the loopback row
      #     input_cost_per_token: 0
      #     output_cost_per_token: 0

      # 10-l-second-lieutenant (OF-1a) — local Strata (NemoChonk). No cloud
      # deployment: Hetzner Inference was retired from this ladder (2026-12-16).
      # reasoning_effort: low on the Strata rows, same trade as 08-l-warrant-officer
      # (docs/ai-ranks.md, "Reasoning effort and thinking budget").
      - model_name: "10-l-second-lieutenant"
        litellm_params:
          model: openai/${localStrataModel}
          api_base: http://127.0.0.1:8080/v1        # server-nike (loopback)
          weight: ${localStrataWeight}
          api_key: strata            # loopback Strata runs with no key set
          reasoning_effort: low           # fallback tier: speed over depth
          reasoning_budget_tokens: 8192   # hard cap; the level is only an instruction
          allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
          order: 2
          timeout: 3600
          stream_timeout: 1800
          num_retries: 1
          max_parallel_requests: 1
        model_info:
          id: 10-l-second-lieutenant-strata-nike
          max_input_tokens: 262144
          supports_vision: false  # text rank; the local model does see images,
                                  # but images are addressed to -v ranks only
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "10-l-second-lieutenant"
        litellm_params:
          model: openai/${localStrataModel}
          api_base: http://127.0.0.1:8082/v1        # server-nike instance 2 (loopback)
          weight: ${localStrataWeight}
          api_key: strata
          reasoning_effort: low           # fallback tier: speed over depth
          reasoning_budget_tokens: 8192   # hard cap; the level is only an instruction
          allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
          order: 2
          timeout: 3600
          stream_timeout: 1800
          num_retries: 1
          max_parallel_requests: 1
        model_info:
          id: 10-l-second-lieutenant-strata-nike-2
          max_input_tokens: 262144
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0
      # - model_name: "10-l-second-lieutenant"
      #   litellm_params:
      #     model: openai/swift-1.5-iq3_xxs
      #     api_base: http://laptop-p16:8080/v1  # laptop-p16
      #     cooldown_time: 300        # fail once, then park the peer for 5 min (no per-request probe)
      #     weight: 35
      #     api_key: strata            # both engines accept the strata key
      #     reasoning_effort: low           # fallback tier: speed over depth
      #     reasoning_budget_tokens: 8192   # hard cap; the level is only an instruction
      #     allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
      #     order: 2
      #     timeout: 3600
      #     stream_timeout: 1800
      #     num_retries: 1
      #     max_parallel_requests: 1
      #   model_info:
      #     id: 10-l-second-lieutenant-strata-p16
      #     max_input_tokens: 262144
      #     supports_vision: false
      #     input_cost_per_token: 0
      #     output_cost_per_token: 0

      # 11-l-lieutenant (OF-1b) — NemoChonk on Strata. The default model.
      # The Strata instance pair at order 1 (see the standing-stack note):
      # least-busy picks the instance with fewer in-flight requests, so the
      # free engine takes the call instead of a weighted coin either way.
      # max_parallel_requests: 1 on each instance — each engine is single-slot:
      # a 429 from one promotes the other mid-retry (same order tier), not the
      # next rank. When both Strata instances fail, 11-l-lieutenant falls through to
      # 10-l-second-lieutenant (the documented "delegates to lower ranks when busy"
      # behavior).
      # reasoning_effort: low, pinned 2026-12-26. This rank carries most
      # traffic and its bulk is workaday (coding Q&A, compaction summaries of
      # ~111k tokens): the live NemoChonk probe shows low/high/max answering
      # identically there while thinking scales ~1x/1.8x/2.6x — at 9.4 tok/s
      # decode the old unpinned default (engine default high) paid ~2x
      # thinking latency on every request for no measured answer gain. Depth
      # is not removed, it is moved to where it is asked for: a request may
      # send its own reasoning_effort (the request wins over the row), and
      # the deep-reasoning slots live in the remote ranks (12-r-captain and
      # up). reasoning_budget_tokens caps runaway loops at temp 1.0; it sits
      # orders of magnitude above the measured low-effort thinking (median
      # 33 words), so normal work never touches it.
      # 256K window: both Strata instances serve --max-context 262144 (live
      # n_ctx), so the rank no longer drops a long prompt early. A prompt
      # above 262144 tokens has no free local deployment left in this
      # ladder.
      - model_name: "11-l-lieutenant"
        litellm_params:
          model: openai/${localStrataModel}
          api_base: http://127.0.0.1:8080/v1        # server-nike (loopback)
          weight: ${localStrataWeight}
          api_key: strata            # loopback Strata runs with no key set
          reasoning_effort: low            # 2026-12-26 probe: identical answers, ~half the thinking of the unpinned high default
          reasoning_budget_tokens: 8192    # hard cap; far above the low-effort mean, catches runaways
          allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
          order: 1
          timeout: 3600
          stream_timeout: 1800
          num_retries: 1
          max_parallel_requests: 1
        model_info:
          id: 11-l-lieutenant-strata-nike
          max_input_tokens: 262144
          supports_vision: false  # text rank; images route via 11-l-lieutenant-v
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "11-l-lieutenant"
        litellm_params:
          model: openai/${localStrataModel}
          api_base: http://127.0.0.1:8082/v1        # server-nike instance 2 (loopback)
          weight: ${localStrataWeight}
          api_key: strata
          reasoning_effort: low            # same policy as the 8080 row (2026-12-26 probe)
          reasoning_budget_tokens: 8192    # hard cap; far above the low-effort mean, catches runaways
          allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
          order: 1
          timeout: 3600
          stream_timeout: 1800
          num_retries: 1
          max_parallel_requests: 1
        model_info:
          id: 11-l-lieutenant-strata-nike-2
          max_input_tokens: 262144
          supports_vision: false  # text rank; images route via 11-l-lieutenant-v
          input_cost_per_token: 0
          output_cost_per_token: 0
      # - model_name: "11-l-lieutenant"
      #   litellm_params:
      #     model: openai/swift-1.5-iq3_xxs
      #     api_base: http://laptop-p16:8080/v1  # laptop-p16
      #     cooldown_time: 300        # fail once, then park the peer for 5 min (no per-request probe)
      #     weight: 35
      #     api_key: strata            # both engines accept the strata key
      #     reasoning_effort: low            # same policy as the nike row
      #     reasoning_budget_tokens: 8192    # hard cap; the level is only an instruction
      #     allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
      #     order: 1
      #     timeout: 3600
      #     stream_timeout: 1800
      #     num_retries: 1
      #     max_parallel_requests: 1
      #   model_info:
      #     id: 11-l-lieutenant-strata-p16
      #     max_input_tokens: 262144
      #     supports_vision: false  # text rank; images route via 11-l-lieutenant-v
      #     input_cost_per_token: 0
      #     output_cost_per_token: 0

      # 11-l-lieutenant-v — SAME model as 11-l-lieutenant (the resident
      # NemoChonk on Strata is natively multimodal, verified by pixel-color
      # tests); the -v suffix exposes the vision slot.
      # max_parallel_requests is tracked per deployment (model_id), so the
      # swift-1.5 pool gets one slot per instance (2 total); 11-l-lieutenant-v uses
      # the same pool. LiteLLM never cascades vision traffic into the text
      # fallback chain because a text session is in flight (or vice versa).
      # Genuine engine contention on any Strata instance is answered by Strata
      # itself (fast 429 -> the router falls through to the next vision rank).
      - model_name: "11-l-lieutenant-v"
        litellm_params:
          model: openai/${localStrataModel}
          api_base: http://127.0.0.1:8080/v1        # server-nike (loopback)
          weight: ${localStrataWeight}
          api_key: strata            # loopback Strata runs with no key set
          reasoning_effort: low            # same policy as 11-l-lieutenant (2026-12-26 probe)
          reasoning_budget_tokens: 8192    # hard cap; far above the low-effort mean, catches runaways
          allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
          order: 1
          timeout: 3600
          stream_timeout: 1800
          num_retries: 1
          max_parallel_requests: 1
        model_info:
          id: 11-l-lieutenant-v-strata-nike
          max_input_tokens: 262144
          supports_vision: true
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "11-l-lieutenant-v"
        litellm_params:
          model: openai/${localStrataModel}
          api_base: http://127.0.0.1:8082/v1        # server-nike instance 2 (loopback)
          weight: ${localStrataWeight}
          api_key: strata
          reasoning_effort: low            # same policy as the 8080 row (2026-12-26 probe)
          reasoning_budget_tokens: 8192    # hard cap; far above the low-effort mean, catches runaways
          allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
          order: 1
          timeout: 3600
          stream_timeout: 1800
          num_retries: 1
          max_parallel_requests: 1
        model_info:
          id: 11-l-lieutenant-v-strata-nike-2
          max_input_tokens: 262144
          supports_vision: true
          input_cost_per_token: 0
          output_cost_per_token: 0
      # - model_name: "11-l-lieutenant-v"
      #   litellm_params:
      #     model: openai/swift-1.5-iq3_xxs
      #     api_base: http://laptop-p16:8080/v1  # laptop-p16
      #     cooldown_time: 300        # fail once, then park the peer for 5 min (no per-request probe)
      #     weight: 35
      #     api_key: strata            # both engines accept the strata key
      #     reasoning_effort: low            # same policy as the nike row
      #     reasoning_budget_tokens: 8192    # hard cap; the level is only an instruction
      #     allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
      #     order: 1
      #     timeout: 3600
      #     stream_timeout: 1800
      #     num_retries: 1
      #     max_parallel_requests: 1
      #   model_info:
      #     id: 11-l-lieutenant-v-strata-p16
      #     max_input_tokens: 262144
      #     supports_vision: true
      #     input_cost_per_token: 0
      #     output_cost_per_token: 0

      # ---------------------------------------------------------------------------
      # Paid ranks (explicit selection only, never an auto-fallback target)
      # ---------------------------------------------------------------------------

      # 12-r-captain (OF-2) — DeepSeek V4.1 Flash: the cheapest paid coder, above the
      # free stack on capability (1M ctx, 384K out, images). Pay-per-token:
      # priced by LiteLLM's cost map from the deepseek/ row (see the off-peak
      # note in the DeepSeek explicit block).
      - model_name: "12-r-captain"
        litellm_params:
          order: 1
          model: deepseek/deepseek-flash
          api_key: os.environ/LITELLM_DEEPSEEK_API_KEY
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: 12-r-captain-deepseek
          max_input_tokens: 1048576
          supports_vision: false  # text rank; images route via 12-r-captain-v

      # 12-r-captain-v — same model as 12-r-captain: GET /v1/models reports
      # input_modalities [text, image] for deepseek-flash.
      - model_name: "12-r-captain-v"
        litellm_params:
          order: 1
          model: deepseek/deepseek-flash
          api_key: os.environ/LITELLM_DEEPSEEK_API_KEY
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: 12-r-captain-v-deepseek
          max_input_tokens: 1048576
          supports_vision: true

      # 13-r-captain-commandant (OF-3) — the mid paid coders, subscription first:
      #   order 1  glm-5-turbo     Z.ai Coding Plan (plan quota, 200K ctx)
      #   order 2  deepseek-v4-pro DeepSeek API (pay-per-token, 1.6T params,
      #                            hardest reasoning, best agentic knowledge)
      # No -v sibling: neither model takes images (Z.ai's vision line is the
      # glm-5.3-flash series; DeepSeek lists Vision "Not supported" for v4-pro).
      - model_name: "13-r-captain-commandant"
        litellm_params:
          model: openai/glm-5-turbo
          api_base: https://api.z.ai/api/coding/paas/v4
          api_key: os.environ/LITELLM_ZAI_API_KEY
          order: 1
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: 13-r-captain-commandant-zai
          max_input_tokens: 200000
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "13-r-captain-commandant"
        litellm_params:
          model: deepseek/deepseek-v4-pro
          api_key: os.environ/LITELLM_DEEPSEEK_API_KEY
          order: 2
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: 13-r-captain-commandant-deepseek
          max_input_tokens: 1048576
          supports_vision: false  # model is text-only: no vision slot for this rank

      # 14-r-major (OF-4) — strong, not frontier. Subscription first, cash last:
      #   order 1  kimi-for-coding  Kimi (K2.8 Preview: performance close to K3,
      #                             1M ctx, the previous-generation flagship)
      #   order 2  glm-5.3-flash    Z.ai Coding Plan (native multimodal MoE, 1M
      #                             ctx, 3x the quota of glm-5.3, 18B active)
      #   order 3  deepseek-v4-pro  DeepSeek API (pay-per-token twin of the
      #                             rank's cash option)
      # glm-5.3-flash is a clear tier below glm-5.3, which is why it sits at
      # 14-r-major and not at 15-r-lieutenant-colonel. 14-r-major stays text-only by contract
      # (plain rank): all of its deployments are image-capable — K2.8 per Kimi's
      # model table and the live /coding/v1/models metadata (supports_image_in:
      # true), the Z.ai row by spec — but images are addressed to 14-r-major-v.
      #
      # Z.ai (official docs, 2026-11-21): GLM-5.3 / GLM-5.3-Flash always
      # reason — requests with thinking disabled are rejected, and
      # `reasoning_effort` (low/high/max, default max) selects the depth.
      # The docs recommend `max` for agent work, so every Z.ai GLM-5.3 /
      # GLM-5.3-Flash deployment in this file pins `reasoning_effort: max`.
      # The pay-per-token glm-5.3-payg row is deliberately left unpinned:
      # CheaperInference is a reseller endpoint with its own parameter
      # contract (unknown params pass through).
      #
      # stream_timeout on the max-effort rows is 180, not the file default
      # of 120: max-effort thinking goes silent mid-stream for more than
      # 120 s. Measured 2026-12-22 — four httpx.ReadTimeout kills on
      # glm-5.3-flash in one hour, each ending the request as
      # MidStreamFallbackError. 180 matches the Strata pattern of worst
      # observed silence plus margin.
      - model_name: "14-r-major"
        litellm_params:
          model: openai/kimi-for-coding
          api_base: https://api.kimi.com/coding/v1
          api_key: os.environ/LITELLM_KIMI_API_KEY
          order: 1
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: 14-r-major-kimi
          max_input_tokens: 1048576
          supports_vision: false  # text rank by contract; the model IS
                                  # image-capable (see 14-r-major-v)
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "14-r-major"
        litellm_params:
          model: openai/glm-5.3-flash
          api_base: https://api.z.ai/api/coding/paas/v4
          api_key: os.environ/LITELLM_ZAI_API_KEY
          reasoning_effort: max   # Z.ai: thinking always on; docs recommend max
          order: 2
          timeout: 600
          stream_timeout: 180    # max-effort thinking silences exceed 120 s
          num_retries: 2
        model_info:
          id: 14-r-major-zai
          max_input_tokens: 1000000
          supports_vision: false  # text rank: the model IS multimodal, images
                                  # are addressed to 14-r-major-v
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "14-r-major"
        litellm_params:
          model: deepseek/deepseek-v4-pro
          api_key: os.environ/LITELLM_DEEPSEEK_API_KEY
          order: 3
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: 14-r-major-deepseek
          max_input_tokens: 1048576
          supports_vision: false

      # 14-r-major-v — the rank's image-capable deployments, stronger first:
      #   order 1  kimi-for-coding  K2.8 (Kimi; image+video per Kimi's model
      #                             table, supports_image_in: true in the live
      #                             GET /coding/v1/models, live pixel tests by
      #                             third parties answered correctly)
      #   order 2  glm-5.3-flash    Z.ai (the series' documented multimodal
      #                             line, 3x the quota — the quota fallback)
      # Format caveat (Kimi docs): image parts must be content-array image_url
      # entries with a base64 data URL; public image URLs are rejected
      # ("unsupported image url" 400).
      - model_name: "14-r-major-v"
        litellm_params:
          model: openai/kimi-for-coding
          api_base: https://api.kimi.com/coding/v1
          api_key: os.environ/LITELLM_KIMI_API_KEY
          order: 1
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: 14-r-major-v-kimi
          max_input_tokens: 1048576
          supports_vision: true
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "14-r-major-v"
        litellm_params:
          model: openai/glm-5.3-flash
          api_base: https://api.z.ai/api/coding/paas/v4
          api_key: os.environ/LITELLM_ZAI_API_KEY
          reasoning_effort: max   # Z.ai: thinking always on; docs recommend max
          order: 2
          timeout: 600
          stream_timeout: 180    # max-effort thinking silences exceed 120 s
          num_retries: 2
        model_info:
          id: 14-r-major-v-zai
          max_input_tokens: 1000000
          supports_vision: true
          input_cost_per_token: 0
          output_cost_per_token: 0

      # 15-r-lieutenant-colonel (OF-5) — the frontier tier, all subscription:
      #   order 1  glm-5.3   Z.ai Coding Plan (dense flagship, 1M ctx, text-only,
      #                       token-efficient per token vs Opus, SWE-bench 95.4)
      #   order 2  k3        Kimi (2.8T / 104B active, 1M ctx on Allegretto,
      #                       natively multimodal; ties GLM-5.3 on the
      #                       Intelligence Index, trails on SWE-bench 93.4 v 95.4)
      #   order 3  k3-256k   Kimi (same model, 262K window, ~half the quota)
      # The pre-call context check drops k3-256k above 262K and the Z.ai row
      # above 1M, so a long prompt lands on the deployment that can hold it.
      - model_name: "15-r-lieutenant-colonel"
        litellm_params:
          model: openai/glm-5.3
          api_base: https://api.z.ai/api/coding/paas/v4
          api_key: os.environ/LITELLM_ZAI_API_KEY
          reasoning_effort: max   # Z.ai: thinking always on; docs recommend max
          order: 1
          timeout: 600
          stream_timeout: 180    # max-effort thinking silences exceed 120 s
          num_retries: 2
        model_info:
          id: 15-r-lieutenant-colonel-zai
          max_input_tokens: 1000000
          supports_vision: false  # GLM-5.3 is text-only by provider spec
          input_cost_per_token: 0
          output_cost_per_token: 0
          # Subscription: quota, not tokens. Off-peak quota window (for
          # planning, not tracking): weekends + Mon-Fri 06:00-10:00 UTC
          # (14:00-18:00 SGT) at 50% credits.
      - model_name: "15-r-lieutenant-colonel"
        litellm_params:
          model: openai/k3
          api_base: https://api.kimi.com/coding/v1
          api_key: os.environ/LITELLM_KIMI_API_KEY
          order: 2
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: 15-r-lieutenant-colonel-kimi-k3
          max_input_tokens: 1048576
          supports_vision: false  # text rank; images route via -v
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "15-r-lieutenant-colonel"
        litellm_params:
          model: openai/k3-256k
          api_base: https://api.kimi.com/coding/v1
          api_key: os.environ/LITELLM_KIMI_API_KEY
          order: 3
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: 15-r-lieutenant-colonel-kimi-k3-256k
          max_input_tokens: 262144
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0

      # 15-r-lieutenant-colonel-v — the rank's image-capable deployments,
      # quota-ordered: k3 (1M, image+video per Kimi's model table) then
      # k3-256k (262K, image only, ~half the quota). glm-5.3 is absent:
      # text-only model.
      # Vision basis (docs/ai-ranks.md "Vision verification"): Kimi's model
      # table declares image input for the K3 line, the live
      # GET /coding/v1/models reports supports_image_in: true, and third-party
      # pixel tests against this endpoint (2026-09/11) answered correctly on
      # both wires. Format caveat: images must be content-array image_url
      # parts with a base64 data URL — public image URLs are rejected.
      # TODO(vision-verify): re-run the pixel test THROUGH the proxy to confirm
      # the LiteLLM passthrough preserves the image part.
      - model_name: "15-r-lieutenant-colonel-v"
        litellm_params:
          model: openai/k3
          api_base: https://api.kimi.com/coding/v1
          api_key: os.environ/LITELLM_KIMI_API_KEY
          order: 1
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: 15-r-lieutenant-colonel-v-k3
          max_input_tokens: 1048576
          supports_vision: true
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "15-r-lieutenant-colonel-v"
        litellm_params:
          model: openai/k3-256k
          api_base: https://api.kimi.com/coding/v1
          api_key: os.environ/LITELLM_KIMI_API_KEY
          order: 2
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: 15-r-lieutenant-colonel-v-k3-256k
          max_input_tokens: 262144
          supports_vision: true
          input_cost_per_token: 0
          output_cost_per_token: 0

      # 16-r-brigadier-general (OF-6) — k3.1-pro @ Kimi: 3T-class flagship, the
      # strongest model in the stack. Thinking-only: the provider rejects
      # requests with thinking disabled, so reasoning_effort is pinned
      # proxy-side (the rank contract keeps provider parameters out of client
      # config). 1M context on Allegretto (legacy plan: 1M for Allegretto+).
      - model_name: "16-r-brigadier-general"
        litellm_params:
          model: openai/k3.1-pro
          api_base: https://api.kimi.com/coding/v1
          order: 1
          api_key: os.environ/LITELLM_KIMI_API_KEY
          reasoning_effort: high   # provider default; thinking cannot be off
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: 16-r-brigadier-general-kimi
          max_input_tokens: 1048576
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0

      # 16-r-brigadier-general-v — same model; Kimi's model table declares
      # image+video input for the K3.1 Pro series, and the 2026-11-17 live test
      # of the K3.1 Pro line against this endpoint answered a solid-red PNG
      # correctly. Same format caveat and same TODO(vision-verify) (through
      # the proxy) as 15-r-lieutenant-colonel-v.
      - model_name: "16-r-brigadier-general-v"
        litellm_params:
          model: openai/k3.1-pro
          api_base: https://api.kimi.com/coding/v1
          order: 1
          api_key: os.environ/LITELLM_KIMI_API_KEY
          reasoning_effort: high
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: 16-r-brigadier-general-v-kimi
          max_input_tokens: 1048576
          supports_vision: true
          input_cost_per_token: 0
          output_cost_per_token: 0

      # ===========================================================================
      # EXPLICIT MODEL NAMES — one name per model, spelled exactly like the
      # upstream id, so a caller can ask for a specific model instead of a rank.
      # Each is a plain model id: asking for it means asking for that model, on
      # the provider named here. No cross-rank fallback in or out. The same
      # model served by several providers (glm-5.3 on the Coding Plan vs the
      # pay-per-token catalog) keeps separate names, so a name never hides a
      # cost class: the plan id draws subscription quota, the -payg id draws
      # cash.
      # ===========================================================================

      # Kimi Code (legacy Allegretto plan: every id below is entitled, and the
      # 1M context on k3.1-pro / k3 is Allegretto's 1M tier)
      - model_name: "k3.1-pro"
        litellm_params:
          model: openai/k3.1-pro
          api_base: https://api.kimi.com/coding/v1
          order: 1
          api_key: os.environ/LITELLM_KIMI_API_KEY
          reasoning_effort: high
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: k3.1-pro-kimi
          max_input_tokens: 1048576
          supports_vision: true   # Kimi model table: image+video; live test
                                  # 2026-11-17 answered a red PNG correctly
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "k3"
        litellm_params:
          model: openai/k3
          api_base: https://api.kimi.com/coding/v1
          order: 1
          api_key: os.environ/LITELLM_KIMI_API_KEY
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: k3-kimi
          max_input_tokens: 1048576
          supports_vision: true   # Kimi model table: image+video; live pixel
                                  # tests 2026-09 answered correctly
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "k3-256k"
        litellm_params:
          model: openai/k3-256k
          api_base: https://api.kimi.com/coding/v1
          order: 1
          api_key: os.environ/LITELLM_KIMI_API_KEY
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: k3-256k-kimi
          max_input_tokens: 262144
          supports_vision: true   # Kimi model table: image only (no video),
                                  # live /v1/models: supports_image_in true
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "kimi-for-coding"
        litellm_params:
          model: openai/kimi-for-coding
          api_base: https://api.kimi.com/coding/v1
          order: 1
          api_key: os.environ/LITELLM_KIMI_API_KEY
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: kimi-for-coding-kimi
          max_input_tokens: 1048576
          supports_vision: true   # Kimi model table: image+video; live
                                  # /v1/models: supports_image_in true, and a
                                  # live pixel test on this id answered
                                  # correctly (supersedes the old repo finding
                                  # — see docs/ai-ranks.md)
          input_cost_per_token: 0
          output_cost_per_token: 0

      # Z.ai Coding Plan (subscription quota; the coding endpoint only — a plan
      # key is rejected on the pay-per-token endpoint)
      - model_name: "glm-5.3"
        litellm_params:
          model: openai/glm-5.3
          api_base: https://api.z.ai/api/coding/paas/v4
          order: 1
          api_key: os.environ/LITELLM_ZAI_API_KEY
          reasoning_effort: max   # Z.ai: thinking always on; docs recommend max
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: glm-5.3-zai
          max_input_tokens: 1000000
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "glm-5.3-flash"
        litellm_params:
          model: openai/glm-5.3-flash
          api_base: https://api.z.ai/api/coding/paas/v4
          order: 1
          api_key: os.environ/LITELLM_ZAI_API_KEY
          reasoning_effort: max   # Z.ai: thinking always on; docs recommend max
          timeout: 600
          stream_timeout: 180    # max-effort thinking silences exceed 120 s
          num_retries: 2
        model_info:
          id: glm-5.3-flash-zai
          max_input_tokens: 1000000
          supports_vision: true
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "glm-5-turbo"
        litellm_params:
          model: openai/glm-5-turbo
          api_base: https://api.z.ai/api/coding/paas/v4
          order: 1
          api_key: os.environ/LITELLM_ZAI_API_KEY
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: glm-5-turbo-zai
          max_input_tokens: 200000
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0

      # DeepSeek API (pay-per-token). Off-peak = 50% outside the peak windows
      # 01:00-04:00 + 06:00-10:00 UTC, i.e. the complement windows 04:00-06:00
      # and 10:00-01:00 — uncomment and fill the rates (standard x 0.5) from the
      # DeepSeek price sheet to track that discount. The same rows back the
      # 12-r-captain / 13-r-captain-commandant / 14-r-major ranks, so enable it once:
      #   model_info:
      #     off_peak_pricing:
      #       hours_utc: ["04:00-06:00", "10:00-01:00"]
      #       input_cost_per_token: ...
      #       output_cost_per_token: ...
      - model_name: "deepseek-flash"
        litellm_params:
          order: 1
          model: deepseek/deepseek-flash
          api_key: os.environ/LITELLM_DEEPSEEK_API_KEY
          timeout: 600
          stream_timeout: 120
        model_info:
          id: deepseek-flash-direct
          max_input_tokens: 1048576

      - model_name: "deepseek-v4-pro"
        litellm_params:
          order: 1
          model: deepseek/deepseek-v4-pro
          api_key: os.environ/LITELLM_DEEPSEEK_API_KEY
          timeout: 600
          stream_timeout: 120
        model_info:
          id: deepseek-v4-pro-direct
          max_input_tokens: 1048576
          supports_vision: false

      # ---------------------------------------------------------------------------
      # UNRANKED — CheaperInference only (wallet-backed reseller, ci_live_ keys):
      # OpenAI/Anthropic models the ladder does not cover, plus the pay-per-token
      # twin of GLM-5.3. Explicit selection, cost-ordered tiers (docs/ai-ranks.md
      # "Pay-as-you-go"), promoted to a general-officer rank only when one moves
      # into standing use. Every model of the ranked providers is in a rank;
      # nothing here is.
      #
      # Cost-tracked: these are real money. LiteLLM looks up pricing in its cost
      # map by `litellm_provider / model_name`; where the cost map has the
      # upstream row (`openai/gpt-5.6-luna`) we let it. Where it does not (the
      # other CI rows), pricing is pinned to zero with a TODO until the actual
      # discounted rates are known.
      # ---------------------------------------------------------------------------
      - model_name: "deepseek-v4.1-flash"
        litellm_params:
          model: openai/deepseek-v4.1-flash
          api_base: https://api.cheaperinference.com/v1
          order: 1
          api_key: os.environ/LITELLM_CHEAPERINFERENCE_API_KEY
          timeout: 600
          stream_timeout: 120
        model_info:
          id: deepseek-v4.1-flash-ci
          max_input_tokens: 1048576
          # TODO: fill CI discounted rates once known; cost map has no row.
          input_cost_per_token: 0
          output_cost_per_token: 0

      - model_name: "gpt-5.6-luna"
        litellm_params:
          model: openai/gpt-5.6-luna
          api_base: https://api.cheaperinference.com/v1
          order: 1
          api_key: os.environ/LITELLM_CHEAPERINFERENCE_API_KEY
          timeout: 600
          stream_timeout: 120
        model_info:
          id: gpt-5.6-luna-ci
          max_input_tokens: 1050000
          pricing_provider: openai

      - model_name: "claude-sonnet-5.5"
        litellm_params:
          model: openai/claude-sonnet-5.5
          api_base: https://api.cheaperinference.com/v1
          order: 1
          api_key: os.environ/LITELLM_CHEAPERINFERENCE_API_KEY
          timeout: 600
          stream_timeout: 120
        model_info:
          id: claude-sonnet-5.5-ci
          max_input_tokens: 1000000
          # TODO: fill CI discounted rates once known; cost map has no row.
          input_cost_per_token: 0
          output_cost_per_token: 0

      - model_name: "claude-opus-5.5"
        litellm_params:
          model: openai/claude-opus-5.5
          api_base: https://api.cheaperinference.com/v1
          order: 1
          api_key: os.environ/LITELLM_CHEAPERINFERENCE_API_KEY
          timeout: 600
          stream_timeout: 120
        model_info:
          id: claude-opus-5.5-ci
          max_input_tokens: 1000000
          # TODO: fill CI discounted rates once known; cost map has no row.
          input_cost_per_token: 0
          output_cost_per_token: 0

      # GLM-5.3 on the pay-per-token catalog: the cash twin of the Coding Plan's
      # glm-5.3 (which is the 15-r-lieutenant-colonel rank, and the explicit `glm-5.3`
      # name above). Named -payg so the plan id and the cash id stay
      # distinguishable at the call site.
      - model_name: "glm-5.3-payg"
        litellm_params:
          model: openai/glm-5.3
          api_base: https://api.cheaperinference.com/v1
          order: 1
          api_key: os.environ/LITELLM_CHEAPERINFERENCE_API_KEY
          timeout: 600
          stream_timeout: 120
        model_info:
          id: glm-5.3-payg-ci
          max_input_tokens: 1000000
          supports_vision: false
          # TODO: fill CI discounted rates once known; cost map has no row.
          input_cost_per_token: 0
          output_cost_per_token: 0


    # -----------------------------------------------------------------------------
    # Router
    # -----------------------------------------------------------------------------
    router_settings:
      # least-busy: pick the deployment with the fewest in-flight requests in
      # the current order tier. The two Strata engines are single-slot
      # (`max_parallel_requests: 1` each), and a weighted random pick
      # (simple-shuffle, the former setting) cannot see queue depth: it sent a
      # request to the busy engine while the other sat free, because it
      # weighted *throughput per engine* (65 / 35) rather than *availability*.
      # Measured 2026-12-11 on the `delegate-11-l-lieutenant` rows: request-duration
      # p50 132 s, p95 273 s; four parallel 16-token probes finished one in
      # 139.6 s and three exceeded 300 s; both slots busy at the same moment.
      # Two saturated single-slot engines under a lottery is what piled work on
      # laptop-p16 while server-nike idled. The `weight:` values stay on the
      # rows for provenance; least-busy does not read them.
      # No rpm/tpm anywhere; order stays a pure priority between tiers: local
      # primary, redundant/cheaper tiers behind it.
      routing_strategy: least-busy

      # LiteLLM's own retry loop. `max_retries` in a request is IGNORED by the
      # proxy (the provider SDK is pinned to 0 to avoid double retries).
      # Precedence: x-litellm-num-retries header > request body > deployment
      # > this default.
      num_retries: 2

      # Park a failing deployment quickly: one failure puts it in a 5s
      # cooldown, so a quota-exhausted subscription costs at most one probe per
      # cycle and the next order tier is promoted mid-retry.
      # The remote Strata rows (laptop-p16, commented out while that host is
      # in repair) override this with a 300 s cooldown: a powered-off peer
      # fails at TCP connect after a long hang, and a 5 s park re-probes it on
      # every request (2026-12-21: laptop-p16 offline for repair made every
      # 11-l-lieutenant request hang).
      allowed_fails: 1
      cooldown_time: 5

      # Pre-call checks: drop deployments whose max_input_tokens is below the
      # prompt length before calling them (long-context requests skip
      # k3-256k and the 10K studio copy without burning a provider call).
      enable_pre_call_checks: true

      # No session affinity for local Strata: least-busy spreads requests
      # across the available Strata instances (server-nike only while the
      # laptop-p16 peer rows are commented out) by in-flight count, without a
      # pinning layer that would route every session to whichever instance
      # served first.

      # Cross-rank fallbacks — local only. 04-l-sergeant falls back to
      # 08-l-warrant-officer because the sergeant's local engines may be absent
      # (for example its Studio backend on desktop-leto stops while games or
      # Steam use the GPU); the edge stays inside the free local stack.
      # Paid ranks are explicit (silent cost escalation is worse than a
      # visible error): 12-r-captain, 12-r-captain-v, 13-r-captain-commandant, 14-r-major,
      # 14-r-major-v, 15-r-lieutenant-colonel, 15-r-lieutenant-colonel-v, 16-r-brigadier-general,
      # 16-r-brigadier-general-v, and every explicit model id — no fallback in or out
      # of any of them.
      fallbacks:
        - 11-l-lieutenant: [10-l-second-lieutenant]
        - 10-l-second-lieutenant: [08-l-warrant-officer]
        - 04-l-sergeant: [08-l-warrant-officer]
        # Vision cascade: -v ranks are the only image slots, so a vision
        # request falls only to another -v rank. Only the free ranks cascade;
        # the paid -v ranks (12-r-captain-v, 14-r-major-v, 15-r-lieutenant-colonel-v,
        # 16-r-brigadier-general-v) are explicit. LiteLLM does NOT filter
        # deployments by vision capability pre-call (no such check exists in
        # 1.86.0 — verified in the source), so vision safety rests on every
        # deployment behind a -v name actually seeing images, plus the
        # client-side modality gate (opencode/pi only send images to
        # attachment-capable names).
        - 11-l-lieutenant-v: [08-l-warrant-officer-v]

      # 11-l-lieutenant -> 10-l-second-lieutenant -> 08-l-warrant-officer is two
      # hops; 04-l-sergeant -> 08-l-warrant-officer is one.
      max_fallbacks: 2

    litellm_settings:
      # Local GGUF backends reject parameters they don't know; drop them
      # instead of failing the request.
      #
      # TRAP: drop_params also drops parameters this LiteLLM does not believe
      # the model supports. `reasoning_effort` is gated per model, and for an
      # id LiteLLM does not know (`swift-1.5-iq3_xxs`, any custom `openai/`
      # model) it is silently removed - no error, no warning, no effect. Every
      # local row that pins reasoning_effort therefore also lists it in
      # allowed_openai_params, which is the documented escape hatch
      # (litellm/utils.py: `allowed_openai_params` is popped from the passed
      # params before the support check). Only the LEVEL needs it:
      # reasoning_budget_tokens is not an OpenAI parameter, so LiteLLM routes it
      # into extra_body via add_provider_specific_params_to_optional_params
      # (upstream LiteLLM 1.86.0 utils.py, lines 4816-4846) and it survives with no allowlist entry; listing it
      # anyway is harmless and keeps each row self-describing.
      # Verified against the pinned LiteLLM
      # 1.86.0: without the allowlist get_optional_params returns
      # {'temperature': 0.1, 'stream': False, 'extra_body': {}} - the effort is
      # gone; with it, {'reasoning_effort': 'low', 'extra_body':
      # {'reasoning_budget_tokens': 4096}} survives.
      drop_params: true
      # Proxy-wide default for deployments without their own timeout.
      request_timeout: 600

    general_settings:
      # Single master key for all clients; PostgreSQL backs the admin UI,
      # virtual keys, budgets and spend logs (see the design doc).
      master_key: os.environ/LITELLM_MASTER_KEY
  '';

  # ---------------------------------------------------------------------------
  # Primary-proxy delegation (see the delegateProxyBaseURL option below).
  #
  # lib/litellm-delegation.nix prepends one order-0 deployment per model name,
  # forwarding to the primary proxy with the master key. The local deployments
  # that follow are untouched, so they answer only when the primary is
  # unreachable, with the pre-delegation failover. The helper is shared with
  # packages/litellm-proxy/home.nix and unit-tested in tests/unit.nix.
  # ---------------------------------------------------------------------------
  delegation = import ../lib/litellm-delegation.nix;

  configText = delegation.apply {
    inherit proxyConfig;
    inherit (cfg) delegateProxyBaseURL;
    inherit (config.networking) hostName;
  };
in
{
  options.services.litellm-proxy = {
    enable = lib.mkEnableOption "LiteLLM proxy (rank gateway for the local + paid LLM backends)";
    port = lib.mkOption {
      type = lib.types.port;
      default = 4000;
      description = "TCP port the proxy listens on (all interfaces; the host firewall scopes it to the private ranges).";
    };
    delegateProxyBaseURL = lib.mkOption {
      # Reject values that would loop (this host's own loopback) or that lack
      # the /v1 suffix the OpenAI SDK needs (a 404 there would silently drop
      # every request to the local rows).
      type = lib.types.addCheck lib.types.str delegation.validBaseURL;
      default = "";
      example = "http://server-nike:4000/v1";
      description = ''
        Base URL of the primary LiteLLM proxy this instance forwards to before
        serving a request itself. When set, every model gets one extra order-0
        deployment that calls this URL with the master key; the local
        deployments stay as the fallback when the primary is unreachable. Empty
        means no delegation: this instance is the primary (server-nike).
        laptop-p16 sets http://server-nike:4000/v1.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.etc = {
      "litellm/config.yaml".text = configText;
      "litellm/derive-keys-env.py".text = deriveKeysEnv;
    };

    systemd.services = {
      # Derives /run/litellm-proxy.env from the agenix-decrypted key secret.
      # Runs before the proxy on every boot/switch; a key rotation changes
      # this unit's start order target, and the proxy's PartOf= below makes it
      # restart when the env is re-derived.
      litellm-proxy-env = {
        description = "Derive LiteLLM proxy key environment from /etc/secrets/opencode-keys.env";
        after = [ "agenix.service" ];
        wants = [ "agenix.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          Restart = "on-failure";
          RestartSec = 5;
          ExecStart = "${pkgs.python3}/bin/python3 /etc/litellm/derive-keys-env.py";
        };
        wantedBy = [ "multi-user.target" ];
      };

      # Writable, pre-restructured copy of the packaged admin UI. Runs before
      # the proxy so LITELLM_UI_PATH is ready and extensionless routes work.
      litellm-proxy-ui = {
        description = "Prepare writable, pre-restructured LiteLLM admin UI";
        after = [ "local-fs.target" ];
        before = [ "litellm-proxy.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          StateDirectory = "litellm";
          ExecStart = prepareUi;
        };
        path = [
          pkgs.coreutils
          pkgs.findutils
        ];
        wantedBy = [ "multi-user.target" ];
      };

      litellm-proxy = {
        description = "LiteLLM proxy — rank gateway for the local + paid LLM backends";
        # user@<uid>.service starts nicky's user manager (logind linger=true);
        # strata.service runs inside it (autoStart=true). The uid is taken from
        # the account so this does not silently point at another user on hosts
        # where the uids differ. After= ensures the proxy does not hit a
        # refused port at boot; Wants= makes it a soft dependency so the proxy
        # still boots if the user manager is absent.
        after = [
          "network-online.target"
          "tailscale.service"
          "litellm-proxy-env.service"
          "litellm-proxy-ui.service"
          "postgresql.service"
          "user@${toString config.users.users.nicky.uid}.service"
        ];
        requires = [
          "litellm-proxy-env.service"
          "litellm-proxy-ui.service"
          "postgresql.service"
        ];
        wants = [
          "network-online.target"
          "tailscale.service"
          "user@${toString config.users.users.nicky.uid}.service"
        ];
        # Prisma needs Node to run the cached CLI, OpenSSL to detect the
        # platform, and the prisma package for the generated Python client.
        path = [
          pkgs.nodejs
          pkgs.openssl
          pkgs.prisma_6
          pkgs.python3Packages.prisma
        ];
        serviceConfig = {
          ExecStart =
            "${pkgs.litellm}/bin/litellm --config /etc/litellm/config.yaml "
            + "--host 0.0.0.0 --port ${toString cfg.port} "
            + "--use_prisma_db_push";
          Environment = [
            # Use httpx instead of LiteLLM 1.86.0's default AiohttpTransport.
            # aiohttp resolves names with aiodns/c-ares, which bypasses NSS and
            # fails on MagicDNS names such as laptop-p16.
            "DISABLE_AIOHTTP_TRANSPORT=True"
            # Writable UI copy: LiteLLM restructures exported HTML routes
            # (e.g. login.html -> login/index.html) on first start.
            "LITELLM_UI_PATH=/var/lib/litellm/ui"
            # Prisma CLI cache built above; all engines are explicit so the
            # CLI never downloads or writes into the read-only Nix store.
            "PRISMA_BINARY_CACHE_DIR=${prismaCli}/cache"
            "PRISMA_QUERY_ENGINE_BINARY=${pkgs.prisma-engines_6}/bin/query-engine"
            "PRISMA_QUERY_ENGINE_LIBRARY=${pkgs.prisma-engines_6}/lib/libquery_engine.node"
            "PRISMA_SCHEMA_ENGINE_BINARY=${pkgs.prisma-engines_6}/bin/schema-engine"
            "PRISMA_ENGINES_CHECKSUM_IGNORE_MISSING=1"
            # LiteLLM's Python client expects Prisma 5.17.0; Prisma 6 engines
            # are protocol-compatible and the generated client is tested.
            "PRISMA_PY_DEBUG_GENERATOR=1"
            # Generated Python client goes before the ungenerated package.
            "PYTHONPATH=${prismaPython}"
          ];
          # systemd exports every LITELLM_* / DATABASE_URL value to the proxy
          # process; the config references the keys via os.environ/.
          EnvironmentFile = "/run/litellm-proxy.env";
          # Persistent spend log + writable UI copy.
          StateDirectory = "litellm";
          WorkingDirectory = "/var/lib/litellm";
          PartOf = [ "litellm-proxy-env.service" ];
          # First start runs `prisma db push` over the full schema; later
          # starts are fast. Keep systemd from killing the migration.
          TimeoutStartSec = "300s";
          # uvicorn's graceful shutdown waits for open connections to close.
          # Agent clients keep idle keep-alive connections pinned, so the
          # process sat in "Waiting for connections to close" until the
          # default 90s TimeoutStopSec expired (measured at the 2026-11-23
          # switch: SIGTERM 08:08:06, SIGKILL 08:09:37). Every switch paid
          # that stall before the new instance could even start importing.
          # Cap it: in-flight requests get 20s, then the cgroup is killed.
          TimeoutStopSec = "20s";
          Restart = "always";
          RestartSec = 5;
        };
        wantedBy = [ "multi-user.target" ];
      };
    };
  };
}
