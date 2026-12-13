# home-manager wrapper for the LiteLLM proxy (services/litellm-proxy.nix).
#
#   imports = [ ../../packages/litellm-proxy/home.nix ];
#   litellm-proxy.enable = true;   # gated per-host on the inference hosts
#
# Runs the same LiteLLM rank-gateway proxy as the NixOS system service
# (server-nike + laptop-p16 when NixOS), but as a **user systemd service**.
# Reads the shared opencode-keys secret via agenix (same .age file, decrypted
# to the user's home), derives the backend keys into a runtime env file, and
# starts `litellm` with the proxy config.
#
# Runs a user-level PostgreSQL 18 instance via systemd (declared in
# nicky-hm.nix) and installs its binaries (home.packages below, inside the same
# gate) and connects the proxy to it via DATABASE_URL. The proxy uses Prisma
# (bundled with litellm) to manage the schema — no separate Prisma build step is
# needed. This enables admin UI login, spend tracking, key management, and
# budgets on the home-manager variant. The NixOS module
# (services/litellm-proxy.nix) has its own PostgreSQL via the NixOS module.
#
# Delegation invariant (laptop-p16): with `delegateProxyBaseURL` set, EVERY
# model group carries exactly one `order: 0` row pointing at the primary proxy,
# above the local rows, and that row has `num_retries: 0`. LiteLLM filters to
# the lowest order tier before it runs the routing strategy
# (router.py:10195), so the primary answers by default whatever the strategy,
# and the local rows answer only when the primary fails. Asserted in
# tests/unit.nix (`testDelegationIsDefaultFirst`).
{ config, lib, pkgs, ... }:

let
  cfg = config.litellm-proxy;

  # Derives $XDG_RUNTIME_DIR/litellm-proxy.env from the shared opencode-keys
  # secret plus the PostgreSQL role password. Writes: all LITELLM_* keys,
  # including LITELLM_MASTER_KEY and DATABASE_URL.
  # Uses pkgs.writeText (not writeShellApplication) so the Python code
  # stays in a .py file and is invoked with python3 — avoiding the bash
  # wrapper mangling Python f-string syntax like {var}.
  deriveKeysPy = pkgs.writeText "litellm-proxy-derive-keys.py" ''
    #!${pkgs.python3.interpreter}
    import json, os, sys

    # Home-manager agenix mounts secrets at /run/user/<uid>/agenix/ (see
    # users/nicky/nicky-hm.nix age.secrets."opencode-keys.env").
    # On NixOS the NixOS module mounts it at /etc/secrets/opencode-keys.env —
    # check both.
    RUN_AGENIX = os.environ.get("XDG_RUNTIME_DIR", "/run/user/1000") + "/agenix"
    candidates = [
        RUN_AGENIX + "/opencode-keys.env",
        "/etc/secrets/opencode-keys.env",
    ]
    SRC = None
    for p in candidates:
        if os.path.isfile(p):
            SRC = p
            break
    if SRC is None:
        print("litellm-proxy: opencode-keys secret not found at " + str(candidates), file=sys.stderr)
        sys.exit(1)

    DST = os.environ.get("XDG_RUNTIME_DIR", "/run/user/1000") + "/litellm-proxy.env"
    DB_PW_FILE = os.environ.get("XDG_RUNTIME_DIR", "/run/user/1000") + "/agenix/pg-nicky-password"

    # env var -> base URL under which the key is stored in the secret
    mapping = {
        "LITELLM_MASTER_KEY": "http://server-nike:4000/v1",
        "LITELLM_UNSLOTH_API_KEY": "http://server-nike:8888/v1",
        "LITELLM_HETZNER_API_KEY": "https://inference.hetzner.com/api/v1",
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
    for var, url in mapping.items():
        value = keys.get(url)
        if not value:
            missing.append(var)
            print("litellm-proxy: no key for " + url + " in " + SRC + "; " + var + " unset", file=sys.stderr)
            continue
        lines.append(var + "=" + value)

    if missing:
        print("litellm-proxy: refusing to start with missing keys: " + ", ".join(missing), file=sys.stderr)
        sys.exit(1)

    try:
        with open(DB_PW_FILE) as fh:
            db_pw = fh.read().strip()
    except FileNotFoundError:
        print("litellm-proxy: " + DB_PW_FILE + " is missing - is agenix activated?", file=sys.stderr)
        sys.exit(1)
    if not db_pw:
        print("litellm-proxy: " + DB_PW_FILE + " is empty", file=sys.stderr)
        sys.exit(1)
    lines.append(
        "DATABASE_URL=postgresql://litellm:" + db_pw +
        "@127.0.0.1:5432/litellm"
    )

    fd = os.open(DST, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as out:
        out.write("\n".join(lines) + "\n")
    print("litellm-proxy: wrote " + DST + " (" + str(len(lines)) + " keys)")
  '';

  # LiteLLM's Python Prisma client is generated from the schema shipped in
  # pkgs.litellm. nixpkgs does not run `prisma generate`, so do it at build time
  # in a writable copy of the prisma Python package. The generated package is
  # put first on PYTHONPATH by the proxy service.
  prismaPython = pkgs.runCommand "litellm-prisma-python" {
    nativeBuildInputs = [
      pkgs.nodejs
      pkgs.openssl
      pkgs.prisma_6
      pkgs.python3Packages.prisma
    ];
  } ''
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

  # Restructure the UI for the home-manager variant.
  # The UI files from LiteLLM's package use flat routes (login.html) but
  # LiteLLM expects nested routes (login/index.html) for SPA fallback.
  # This activation script restructures them once; the UI then works for
  # all pages including admin features (login, spend tracking, etc.).
  litellmHomeDir = "${config.home.homeDirectory}/.local/state/litellm-proxy/ui";
  prepareUi = pkgs.writeShellScript "litellm-prepare-ui-home" ''
    set -euo pipefail

    UI=${litellmHomeDir}
    SRC=${pkgs.litellm}/lib/python3.13/site-packages/litellm/proxy/_experimental/out

    if [ -f "$UI/.litellm_ui_ready" ] && [ "$(cat "$UI/.litellm_source" 2>/dev/null || true)" = "$SRC" ]; then
      exit 0
    fi

    mkdir -p "$UI"
    rm -rf "$UI"/*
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

  # The proxy configuration — same as services/litellm-proxy.nix but with
  # laptop-p16's Strata rows pointing to localhost (8080) instead of the
  # Tailscale address on server-nike.
  proxyConfig = ''
    model_list:

      # ===========================================================================
      # RANK LADDER
      # ===========================================================================

      # Sergeant (OR-4) — fast executor. Local first: this host's Strata engine
      # at order 1 (weight 35, the laptop-p16 throughput; the instance delegates
      # to server-nike, so these rows only serve during a primary outage),
      # Unsloth Studio fallback only when Strata is absent (order 2, costs a
      # model load).
      - model_name: "sergeant"
        litellm_params:
          model: openai/swift-1.5-iq3_xxs
          api_base: http://127.0.0.1:8080/v1        # local Strata (this host)
          weight: 35
          api_key: strata
          temperature: 0.1
          reasoning_effort: low            # fast-executor tier; Strata defaults to high
          reasoning_budget_tokens: 4096    # hard cap; the level is only an instruction
          allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
          order: 1
          timeout: 300
          stream_timeout: 180
          num_retries: 1
          max_parallel_requests: 1
        model_info:
          id: sergeant-swift1.5-local
          max_input_tokens: 262144
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "sergeant"
        litellm_params:
          model: openai/unsloth/NVIDIA-Nemotron-3.5-Bolt-E4B-GGUF
          api_base: http://127.0.0.1:8888/v1
          api_key: os.environ/LITELLM_UNSLOTH_API_KEY
          temperature: 0.1
          order: 2
          timeout: 120
          stream_timeout: 30
          num_retries: 1
        model_info:
          id: sergeant-studio
          max_input_tokens: 128256
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0

      # Warrant Officer (OR-8) — Qwen3.6-35B-A3B on Hetzner, with Strata
      # (swift-1.5) as the fallback.
      # reasoning_effort: low on the Strata row only: it fires when the free
      # cloud tier is exhausted or absent, where a shorter think beats 4.85
      # GPQA points (Swift card: xhigh 89.60, low 84.75, a measured 2.96x fewer
      # thinking tokens; Strata's `high` IS `xhigh`, the template default).
      # Order 1 keeps the provider default - Hetzner exposes no effort control.
      # Policy: docs/ai-ranks.md, "Reasoning effort and thinking budget".
      - model_name: "warrant-officer"
        litellm_params:
          model: openai/Qwen/Qwen3.6-35B-A3B-FP8
          api_base: https://inference.hetzner.com/v1
          api_key: os.environ/LITELLM_HETZNER_API_KEY
          order: 1
          timeout: 300
          stream_timeout: 60
          num_retries: 2
        model_info:
          id: warrant-officer-hetzner
          max_input_tokens: 262144
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "warrant-officer"
        litellm_params:
          model: openai/swift-1.5-iq3_xxs
          api_base: http://127.0.0.1:8080/v1        # local Strata
          weight: 35
          api_key: strata
          reasoning_effort: low           # fallback tier: speed over depth
          reasoning_budget_tokens: 8192   # hard cap; the level is only an instruction
          allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
          order: 2
          timeout: 600
          stream_timeout: 180
          num_retries: 1
          max_parallel_requests: 1
        model_info:
          id: warrant-officer-strata-local
          max_input_tokens: 262144
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0

      # Warrant Officer (vision)
      - model_name: "warrant-officer-v"
        litellm_params:
          model: openai/Qwen/Qwen3.6-35B-A3B-FP8
          api_base: https://inference.hetzner.com/v1
          api_key: os.environ/LITELLM_HETZNER_API_KEY
          order: 1
          timeout: 300
          stream_timeout: 60
          num_retries: 2
        model_info:
          id: warrant-officer-v-hetzner
          max_input_tokens: 262144
          supports_vision: true
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "warrant-officer-v"
        litellm_params:
          model: openai/swift-1.5-iq3_xxs
          api_base: http://127.0.0.1:8080/v1        # local Strata
          weight: 35
          api_key: strata
          reasoning_effort: low           # fallback tier: speed over depth
          reasoning_budget_tokens: 8192   # hard cap; the level is only an instruction
          allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
          order: 2
          timeout: 600
          stream_timeout: 180
          num_retries: 1
          max_parallel_requests: 1
        model_info:
          id: warrant-officer-v-strata-local
          max_input_tokens: 262144
          supports_vision: true
          input_cost_per_token: 0
          output_cost_per_token: 0

      # Second Lieutenant (OF-1a)
      # The Strata fallback is the 177B Flash-Next derivative, not a 27B (Swift
      # 1.5 ships as two models, and only Flash-Next is deployed here). It runs
      # reasoning_effort: low - fallback tier, same trade as warrant-officer.
      - model_name: "second-lieutenant"
        litellm_params:
          model: openai/Qwen3.8-27B
          api_base: https://inference.hetzner.com/v1
          api_key: os.environ/LITELLM_HETZNER_API_KEY
          order: 1
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: second-lieutenant-hetzner
          max_input_tokens: 262144
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "second-lieutenant"
        litellm_params:
          model: openai/swift-1.5-iq3_xxs
          api_base: http://127.0.0.1:8080/v1        # local Strata
          weight: 35
          api_key: strata
          reasoning_effort: low           # fallback tier: speed over depth
          reasoning_budget_tokens: 8192   # hard cap; the level is only an instruction
          allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]
          order: 2
          timeout: 600
          stream_timeout: 180
          num_retries: 1
          max_parallel_requests: 1
        model_info:
          id: second-lieutenant-strata-local
          max_input_tokens: 262144
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0

      # Lieutenant (OF-1b) — Swift 1.5 on Strata. The default model.
      - model_name: "lieutenant"
        litellm_params:
          model: openai/swift-1.5-iq3_xxs
          api_base: http://127.0.0.1:8080/v1        # local Strata
          weight: 35
          api_key: strata
          order: 1
          timeout: 600
          stream_timeout: 180
          num_retries: 1
          max_parallel_requests: 1
        model_info:
          id: lieutenant-strata-local
          max_input_tokens: 262144
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0

      # Lieutenant (vision)
      - model_name: "lieutenant-v"
        litellm_params:
          model: openai/swift-1.5-iq3_xxs
          api_base: http://127.0.0.1:8080/v1        # local Strata
          weight: 35
          api_key: strata
          order: 1
          timeout: 600
          stream_timeout: 180
          num_retries: 1
          max_parallel_requests: 1
        model_info:
          id: lieutenant-v-strata-local
          max_input_tokens: 262144
          supports_vision: true
          input_cost_per_token: 0
          output_cost_per_token: 0

      # ---------------------------------------------------------------------------
      # Paid ranks (explicit selection only)
      # ---------------------------------------------------------------------------

      # Captain (OF-2) — DeepSeek V4.1 Flash
      - model_name: "captain"
        litellm_params:
          order: 1
          model: deepseek/deepseek-flash
          api_key: os.environ/LITELLM_DEEPSEEK_API_KEY
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: captain-deepseek
          max_input_tokens: 1048576
          supports_vision: false
      - model_name: "captain-v"
        litellm_params:
          order: 1
          model: deepseek/deepseek-flash
          api_key: os.environ/LITELLM_DEEPSEEK_API_KEY
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: captain-v-deepseek
          max_input_tokens: 1048576
          supports_vision: true

      # Captain Commandant (OF-3)
      - model_name: "captain-commandant"
        litellm_params:
          model: openai/glm-5-turbo
          api_base: https://api.z.ai/api/coding/paas/v4
          api_key: os.environ/LITELLM_ZAI_API_KEY
          order: 1
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: captain-commandant-zai
          max_input_tokens: 200000
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "captain-commandant"
        litellm_params:
          model: deepseek/deepseek-v4-pro
          api_key: os.environ/LITELLM_DEEPSEEK_API_KEY
          order: 2
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: captain-commandant-deepseek
          max_input_tokens: 1048576
          supports_vision: false

      # Major (OF-4)
      - model_name: "major"
        litellm_params:
          model: openai/kimi-for-coding
          api_base: https://api.kimi.com/coding/v1
          api_key: os.environ/LITELLM_KIMI_API_KEY
          order: 1
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: major-kimi
          max_input_tokens: 1048576
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "major"
        litellm_params:
          model: openai/glm-5.3-flash
          api_base: https://api.z.ai/api/coding/paas/v4
          api_key: os.environ/LITELLM_ZAI_API_KEY
          reasoning_effort: max
          order: 2
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: major-zai
          max_input_tokens: 1000000
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "major"
        litellm_params:
          model: deepseek/deepseek-v4-pro
          api_key: os.environ/LITELLM_DEEPSEEK_API_KEY
          order: 3
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: major-deepseek
          max_input_tokens: 1048576
          supports_vision: false

      # Major (vision)
      - model_name: "major-v"
        litellm_params:
          model: openai/kimi-for-coding
          api_base: https://api.kimi.com/coding/v1
          api_key: os.environ/LITELLM_KIMI_API_KEY
          order: 1
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: major-v-kimi
          max_input_tokens: 1048576
          supports_vision: true
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "major-v"
        litellm_params:
          model: openai/glm-5.3-flash
          api_base: https://api.z.ai/api/coding/paas/v4
          api_key: os.environ/LITELLM_ZAI_API_KEY
          reasoning_effort: max
          order: 2
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: major-v-zai
          max_input_tokens: 1000000
          supports_vision: true
          input_cost_per_token: 0
          output_cost_per_token: 0

      # Lieutenant Colonel (OF-5)
      - model_name: "lieutenant-colonel"
        litellm_params:
          model: openai/glm-5.3
          api_base: https://api.z.ai/api/coding/paas/v4
          api_key: os.environ/LITELLM_ZAI_API_KEY
          reasoning_effort: max
          order: 1
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: lieutenant-colonel-zai
          max_input_tokens: 1000000
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "lieutenant-colonel"
        litellm_params:
          model: openai/k3
          api_base: https://api.kimi.com/coding/v1
          api_key: os.environ/LITELLM_KIMI_API_KEY
          order: 2
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: lieutenant-colonel-kimi-k3
          max_input_tokens: 1048576
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "lieutenant-colonel"
        litellm_params:
          model: openai/k3-256k
          api_base: https://api.kimi.com/coding/v1
          api_key: os.environ/LITELLM_KIMI_API_KEY
          order: 3
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: lieutenant-colonel-kimi-k3-256k
          max_input_tokens: 262144
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0

      # Lieutenant Colonel (vision)
      - model_name: "lieutenant-colonel-v"
        litellm_params:
          model: openai/k3
          api_base: https://api.kimi.com/coding/v1
          api_key: os.environ/LITELLM_KIMI_API_KEY
          order: 1
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: lc-v-k3
          max_input_tokens: 1048576
          supports_vision: true
          input_cost_per_token: 0
          output_cost_per_token: 0
      - model_name: "lieutenant-colonel-v"
        litellm_params:
          model: openai/k3-256k
          api_base: https://api.kimi.com/coding/v1
          api_key: os.environ/LITELLM_KIMI_API_KEY
          order: 2
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: lc-v-k3-256k
          max_input_tokens: 262144
          supports_vision: true
          input_cost_per_token: 0
          output_cost_per_token: 0

      # Brigadier General (OF-6) — k3.1-pro @ Kimi
      - model_name: "brigadier-general"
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
          id: brigadier-general-kimi
          max_input_tokens: 1048576
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0

      # Brigadier General (vision)
      - model_name: "brigadier-general-v"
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
          id: brigadier-general-v-kimi
          max_input_tokens: 1048576
          supports_vision: true
          input_cost_per_token: 0
          output_cost_per_token: 0

      # ===========================================================================
      # EXPLICIT MODEL NAMES
      # ===========================================================================

      # Kimi Code (legacy Allegretto plan)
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
          supports_vision: true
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
          supports_vision: true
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
          supports_vision: true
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
          supports_vision: true
          input_cost_per_token: 0
          output_cost_per_token: 0

      # Z.ai Coding Plan
      - model_name: "glm-5.3"
        litellm_params:
          model: openai/glm-5.3
          api_base: https://api.z.ai/api/coding/paas/v4
          order: 1
          api_key: os.environ/LITELLM_ZAI_API_KEY
          reasoning_effort: max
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
          reasoning_effort: max
          timeout: 600
          stream_timeout: 120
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

      # DeepSeek API (pay-per-token)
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

      # HETZNER FREE CLOUD
      - model_name: "Qwen/Qwen3.6-35B-A3B"
        litellm_params:
          model: openai/Qwen/Qwen3.6-35B-A3B
          api_base: https://inference.hetzner.com/v1
          order: 1
          api_key: os.environ/LITELLM_HETZNER_API_KEY
          timeout: 300
          stream_timeout: 60
          num_retries: 2
        model_info:
          id: hetzner-qwen3.6-35b-a3b
          max_input_tokens: 262144
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0

      - model_name: "Qwen/Qwen3.6-35B-A3B-FP8"
        litellm_params:
          model: openai/Qwen/Qwen3.6-35B-A3B-FP8
          api_base: https://inference.hetzner.com/v1
          order: 1
          api_key: os.environ/LITELLM_HETZNER_API_KEY
          timeout: 300
          stream_timeout: 60
          num_retries: 2
        model_info:
          id: hetzner-qwen3.6-35b-a3b-fp8
          max_input_tokens: 262144
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0

      - model_name: "Qwen/Qwen3.8-27B"
        litellm_params:
          model: openai/Qwen/Qwen3.8-27B
          api_base: https://inference.hetzner.com/v1
          order: 1
          api_key: os.environ/LITELLM_HETZNER_API_KEY
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: hetzner-qwen3.8-27b-prefixed
          max_input_tokens: 262144
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0

      - model_name: "Qwen3.8-27B"
        litellm_params:
          model: openai/Qwen3.8-27B
          api_base: https://inference.hetzner.com/v1
          order: 1
          api_key: os.environ/LITELLM_HETZNER_API_KEY
          timeout: 600
          stream_timeout: 120
          num_retries: 2
        model_info:
          id: hetzner-qwen3.8-27b
          max_input_tokens: 262144
          supports_vision: false
          input_cost_per_token: 0
          output_cost_per_token: 0

      # ---------------------------------------------------------------------------
      # UNRANKED — CheaperInference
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
          input_cost_per_token: 0
          output_cost_per_token: 0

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
          input_cost_per_token: 0
          output_cost_per_token: 0


    # -----------------------------------------------------------------------------
    # Router
    # -----------------------------------------------------------------------------
    router_settings:
      # least-busy, same as the primary instance: this host delegates every
      # model to server-nike (order 0), so its own rows only answer when the
      # primary is unreachable — but the delegated rows and the local fallback
      # rows must not be chosen by a weighted lottery either. Measured
      # 2026-12-11: the primary's two single-slot Strata engines were both
      # saturated, so queue depth, not throughput weights, has to decide.
      routing_strategy: least-busy
      num_retries: 2
      allowed_fails: 1
      cooldown_time: 5
      enable_pre_call_checks: true

      fallbacks:
        - lieutenant: [second-lieutenant]
        - second-lieutenant: [warrant-officer]
        - lieutenant-v: [warrant-officer-v]

      max_fallbacks: 2

    litellm_settings:
      # drop_params: true also drops parameters LiteLLM does not believe the
      # model supports. `reasoning_effort` is gated per model, and for an id it
      # does not know (`swift-1.5-iq3_xxs`) it is silently removed. Every local
      # row that pins reasoning_effort also lists it in allowed_openai_params;
      # without that the pin is a no-op. Only the LEVEL needs it:
      # reasoning_budget_tokens is not an OpenAI param, so LiteLLM puts it in
      # extra_body and it survives either way. Verified on LiteLLM 1.86.0.
      drop_params: true
      request_timeout: 600

    general_settings:
      master_key: os.environ/LITELLM_MASTER_KEY
  '';

  # ---------------------------------------------------------------------------
  # Primary-proxy delegation — shared with services/litellm-proxy.nix through
  # lib/litellm-delegation.nix (unit-tested in tests/unit.nix).
  #
  # CachyOS on laptop-p16 sets delegateProxyBaseURL to server-nike's proxy, so
  # that instance forwards every model to the primary first and falls back to
  # the local deployments (unchanged failover) only when the primary is
  # unreachable.
  # ---------------------------------------------------------------------------
  delegation = import ../../lib/litellm-delegation.nix;

  configText = delegation.apply {
    inherit proxyConfig;
    delegateProxyBaseURL = cfg.delegateProxyBaseURL;
    hostName = config.commonHm.hostName;
  };

in
{
  options.litellm-proxy = {
    enable = lib.mkEnableOption "LiteLLM proxy (rank gateway for the local + paid LLM backends)";
    port = lib.mkOption {
      type = lib.types.port;
      default = 4000;
      description = "TCP port the proxy listens on.";
    };
    delegateProxyBaseURL = lib.mkOption {
      # Reject values that would loop (this host's own loopback) or that lack
      # the /v1 suffix the OpenAI SDK needs.
      type = lib.types.addCheck lib.types.str delegation.validBaseURL;
      default = "";
      example = "http://server-nike:4000/v1";
      description = ''
        Base URL of the primary LiteLLM proxy this instance forwards to before
        serving a request itself. When set, every model gets one extra order-0
        deployment that calls this URL with the master key; the local
        deployments stay as the fallback when the primary is unreachable. Empty
        means no delegation. CachyOS on laptop-p16 sets
        http://server-nike:4000/v1.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # The admin UI's database server binaries. Where this proxy runs as a user
    # service, its backend is a user-level PostgreSQL (the systemd units live in
    # users/nicky/nicky-hm.nix, gated on the same flag: laptop-p16 under
    # CachyOS), so the module that needs the server installs it, and nowhere
    # else. On the NixOS hosts LiteLLM's database is the system cluster
    # (services/postgresql.nix), which ships its own psql, and this block never
    # evaluates.
    home.packages = [ pkgs.postgresql_18 ];

    # Derive %t/litellm-proxy.env ($XDG_RUNTIME_DIR/litellm-proxy.env) from the
    # shared opencode-keys secret. /run/user/<uid> is not cleaned by
    # systemd-tmpfiles, unlike /tmp.
    # The secret is decrypted by home-manager's agenix module into
    # $HOME/.ssh/agenix_<user>. On nicky's host, that's
    # $HOME/.ssh/agenix_opencode_keys.env (the secret name from
    # users/opencode.nix).
    systemd.user.services.litellm-proxy-derive-keys = {
      Unit.Description = "Derive LiteLLM proxy key environment from opencode-keys secret";
      Unit.After = [ "default.target" ];
      Install.WantedBy = [ "default.target" ];
      Service = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${pkgs.python3}/bin/python3 ${deriveKeysPy}";
      };
    };

    # DATABASE_URL is derived from the opencode-keys secret plus the
    # PostgreSQL role password by deriveKeysPy at every start, so a key
    # rotation is picked up without rebuilding.

    # Restructure UI at activation (not a service — just a home-manager
    # activation script). The UI needs HTML route restructuring
    # (login.html -> login/index.html) for SPA fallback to work.
    home.activation.restructureLitellmUi = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      ${prepareUi}
    '';

    # The proxy itself.
    systemd.user.services.litellm-proxy = {
      Unit = {
        Description = "LiteLLM proxy — rank gateway for the local + paid LLM backends";
        After = [
          "network-online.target"
          "litellm-proxy-derive-keys.service"
          "postgresql.service"
        ];
        Requires = [
          "litellm-proxy-derive-keys.service"
          "postgresql.service"
        ];
        Wants = [ "network-online.target" ];
      };
      Service = {
        Type = "simple";
        ExecStart =
          "${pkgs.litellm}/bin/litellm --config ${pkgs.writeText "litellm-config.yaml" configText} "
          + "--host 0.0.0.0 --port ${toString cfg.port}";
        EnvironmentFile = [ "%t/litellm-proxy.env" ];
        Environment = [
          # Use httpx instead of LiteLLM 1.86.0's default AiohttpTransport.
          # aiohttp resolves names with aiodns/c-ares, which bypasses NSS and
          # fails on MagicDNS names such as server-nike (lib/litellm-delegation.nix).
          "DISABLE_AIOHTTP_TRANSPORT=True"
          # Serve the restructured UI (flat → nested routes via activation
          # script) from the home-manager state directory.
          "LITELLM_UI_PATH=${litellmHomeDir}"
          # Python Prisma client — generated from litellm's schema at build time.
          # Must be first on PYTHONPATH so litellm imports it before the nixpkgs version.
          "PYTHONPATH=${prismaPython}"
          # Prisma CLI cache and engine binaries — lets litellm run `prisma db push`
          # / `prisma migrate diff` at startup without downloading anything.
          "PRISMA_BINARY_CACHE_DIR=${prismaCli}/cache"
          "PRISMA_QUERY_ENGINE_BINARY=${pkgs.prisma-engines_6}/bin/query-engine"
          "PRISMA_QUERY_ENGINE_LIBRARY=${pkgs.prisma-engines_6}/lib/libquery_engine.node"
          "PRISMA_SCHEMA_ENGINE_BINARY=${pkgs.prisma-engines_6}/bin/schema-engine"
        ];
        TimeoutStartSec = "300s";
        TimeoutStopSec = "20s";
        Restart = "always";
        RestartSec = 5;
      };
      Install.WantedBy = [ "default.target" ];
    };
  };
}
