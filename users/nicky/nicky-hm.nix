# Standalone home-manager config for nicky.
# Build/apply via the consolidated flake: home-manager switch --flake ~/code/nixos-config/users
# (or per-host via the main flake's home-manager.users.nicky).
#
{
  config,
  pkgs,
  lib,
  ...
}:

let
  # Tresorit FHS environment definition
  tresoritFHS = pkgs.buildFHSEnv {
    name = "tresorit-fhs";
    targetPkgs =
      pkgs: with pkgs; [
        qt5.qtbase
        libsForQt5.qtscript
        libsForQt5.qtx11extras
        libsForQt5.qtdeclarative
        libsForQt5.qtsvg
        libsForQt5.qtgraphicaleffects
        libsForQt5.qtquickcontrols2
        libsForQt5.qtwayland
        fuse
        libxcb
        libx11
        glibc
        libgcc
        pcre2
        libcap
        libxcb-wm
        libxcb-image
        libxcb-keysyms
        libxcb-render-util
        libxkbcommon
        libxext
        xcb-util-cursor
        xcbutilxrm
        libGLU
        libGL
        krb5
      ];
    runScript = "bash";
    meta = with pkgs.lib; {
      description = "FHS environment for Tresorit";
    };
  };
  # True when this config targets laptop-p16, carried via commonHm.hostName.
  # That option is set by the standalone flake (users/flake.nix, used on
  # CachyOS) and by the NixOS host (hosts/laptop-p16/laptop-p16.nix). Note
  # config.networking.hostName is NOT reachable inside home-manager modules
  # (they expose their own config namespace), so it cannot be used here.
  isP16 = config.commonHm.hostName == "laptop-p16";
  # True when this config targets server-nike (Dell 5810). It runs the same
  # software stack as laptop-p16 — its intended use is inference (daily),
  # with desktop use in between — and the hardware qualifies: RTX 3060 12GB
  # (Ampere GA106, sm_86, above the image's sm_75 floor) + 96 GiB RAM for
  # Strata's expert arena.
  isNike = config.commonHm.hostName == "server-nike";
  # True when this config is built by the standalone CachyOS flake
  # (users/flake.nix). On CachyOS the engine's host tuning lives in /etc
  # (hosts/laptop-p16/cachyos/), because no NixOS system module runs there; on
  # the NixOS host it is provided by hosts/laptop-p16/ instead. Gating keeps
  # the CachyOS-only activation out of a future NixOS install.
  isCachyOS = config.commonHm.isCachyOS;
  # Runtime path of nicky's agenix-decrypted personal API keys (see age.secrets).
  nickyApiKeysPath = config.age.secrets."nicky.nix".path;
  # The only host where a *user-level* PostgreSQL is the intended server: the
  # CachyOS laptop-p16, which runs the home-manager LiteLLM proxy
  # (litellm-proxy.enable below). Every NixOS host serves LiteLLM from the
  # system cluster (services/postgresql.nix creates the litellm database when
  # services.litellm-proxy.enable is on), so a user cluster there serves nobody
  # and competes with that cluster for port 5432.
  userPostgresHere = isP16 && isCachyOS;
in
{
  imports = [
    ../common-hm.nix
    ../emacs-adult.nix
    ../../packages/strata/home.nix
    ../../packages/unsloth-studio/home.nix
    ../../packages/litellm-proxy/home.nix
    ../../packages/kintsugi-27b/home.nix
    ../natural-scroll.nix
    ../nix-serve.nix
    ../opencode.nix
    ../graphrag-watch.nix
    ../../packages/orca/home.nix
    ../../packages/browseros/home.nix
    ../../packages/libreoffice-mcp/home.nix
    ../../packages/opencode-desktop/home.nix
    ../../packages/rea/home.nix
    ../../packages/herdr/home.nix
  ];

  # Global opencode provider/model config (deepseek, Z.AI GLM Coding Plan
  # subscription, Kimi, Hetzner).
  opencode.enable = true;
  # Standalone GraphRAG change detector: marks content edited outside opencode
  # (pi, IDE, scripts) dirty so the next build picks it up. See graphrag-watch.nix.
  graphragWatch.enable = true;
  # On CachyOS there is no system agenix / /etc/secrets, so source the provider
  # keys from the home-manager agenix secret decrypted with ~/.ssh/agenix_nicky
  # (see the `age` block below). On NixOS hosts keep the default /etc/secrets.
  opencode.envFile = lib.mkIf config.commonHm.isCachyOS config.age.secrets."opencode-keys.env".path;

  # Orca (agent development environment): the desktop client on every host, and
  # on the inference hosts (laptop-p16, server-nike) the always-on runtime
  # server (`orca-ide serve`) that other clients pair to over Tailscale.
  # Per-user: it runs as nicky, so the agent CLIs it drives use nicky's PATH
  # and credentials.
  orca.enable = true;

  # BrowserOS neo: agent-driven browser for AI assistants (MCP), runs with the
  # user's real logins in its own profile.
  browseros.enable = true;

  # hermes-agent: route through the LiteLLM rank gateway on server-nike. The
  # `model.default` uses a rank name (lieutenant) so the proxy handles routing,
  # fallback and cost tracking. The unsloth studio custom provider stays so
  # local inference models are still reachable for experimentation.
  #
  # The gateway and the two subscription backends are registered as hermes
  # custom_providers, so hermes also has a path that does NOT depend on the
  # gateway: when the proxy is down, switch provider to zai-coding or
  # kimi-code and the request goes to the plan endpoint itself (the built-in
  # deepseek provider is a third direct path; hermes auth manages its
  # DEEPSEEK_API_KEY in ~/.hermes/.env). Credentials ride via key_env -> the
  # vars writeHermesEnv upserts into ~/.hermes/.env (hermes' own API-key
  # file, loaded into the process env at startup), sourced from the same
  # opencode-keys agenix secret as every other key file. The proxy entry also
  # fixes gateway auth itself: until now hermes had no stored credential for
  # model.provider=proxy (no custom_providers entry named proxy, no key_env,
  # no auth pool), so its provider resolver came back empty — hermes could
  # not authenticate a gateway request at all (the proxy requires the master
  # key).
  #
  # Written as an activation running after herdrIntegrations: the herdr
  # integration install command rewrites the model/provider/base_url section,
  # so a plain home.file would be clobbered. This activation patches those
  # three fields (and adds the orca-status plugin) after herdr finishes.
  # custom_providers is upserted the same way: entries with our names are
  # replaced, every other entry (hermes' own, e.g. unsloth studio) survives.
  # The gateway URL is per-host (config.opencode.proxyBaseURL): the local
  # proxy on NixOS server-nike / laptop-p16, the server-nike gateway over
  # Tailscale elsewhere — the same value opencode/pi point at.
  home.activation.writeHermesConfig =
    lib.hm.dag.entryAfter [ "writeBoundary" "herdrIntegrations" "writeHermesEnv" ]
      ''
        # Bootstrap: create ~/.hermes/config.yaml if nothing else did (herdr's
        # `integration install hermes` usually does; on a fresh home the patch
        # below would otherwise skip forever and hermes would start with no
        # provider config). Skips a file that already has content, replaces an
        # empty one (yq -i no-ops on empty input). Dry-run safe: $DRY_RUN_CMD
        # prefix, no shell redirection.
        $DRY_RUN_CMD ${pkgs.python3}/bin/python3 - "$HOME" <<'PYEOF'
        import os, sys

        path = os.path.join(sys.argv[1], ".hermes", "config.yaml")
        if os.path.exists(path) and os.path.getsize(path) > 0:
            sys.exit(0)
        os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
        fd = os.open(path, os.O_WRONLY | os.O_CREAT, 0o600)
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w") as out:
            out.write("model:\n  default: lieutenant\n  provider: proxy\n  base_url: ${config.opencode.proxyBaseURL}\ncustom_providers: []\n")
        print(f"hermes: created base config {path}")
        PYEOF
        # Patch any existing mapping (herdr-created, hermes-created, or the base
        # above). type == "object" also covers a file that exists without a model
        # section yet (herdr's first state), which the old .model.default guard
        # skipped.
        if $DRY_RUN_CMD ${pkgs.yq}/bin/yq -e 'type == "object"' "$HOME/.hermes/config.yaml" >/dev/null 2>&1; then
          $DRY_RUN_CMD ${pkgs.yq}/bin/yq -iy '
            .model = {"default": "lieutenant", "provider": "proxy", "base_url": "${config.opencode.proxyBaseURL}"}
          ' "$HOME/.hermes/config.yaml"
          $DRY_RUN_CMD ${pkgs.yq}/bin/yq -iy '.plugins.enabled += ["orca-status"]' "$HOME/.hermes/config.yaml"
          # Gateway + direct subscription providers (idempotent: same-named
          # entries are replaced, unknown ones kept). key_env names point at the
          # vars written by writeHermesEnv; hermes' named-custom branch supplies
          # them as the bearer credential.
          $DRY_RUN_CMD ${pkgs.yq}/bin/yq -iy '
            .custom_providers = ((.custom_providers // []) | map(select(.name != "proxy" and .name != "zai-coding" and .name != "kimi-code"))) + [
              {"name": "proxy", "base_url": "${config.opencode.proxyBaseURL}", "key_env": "LITELLM_MASTER_KEY", "model": "lieutenant", "models": {"lieutenant": {}}},
              {"name": "zai-coding", "base_url": "https://api.z.ai/api/coding/paas/v4", "key_env": "ZAI_CODING_API_KEY", "model": "glm-5.3", "models": {"glm-5.3": {}, "glm-5.3-flash": {}, "glm-5-turbo": {}}},
              {"name": "kimi-code", "base_url": "https://api.kimi.com/coding/v1", "key_env": "KIMI_CODE_API_KEY", "model": "k3.1-pro", "models": {"k3.1-pro": {}, "k3": {}, "k3-256k": {}, "kimi-for-coding": {}}}
            ]
          ' "$HOME/.hermes/config.yaml"
        else
          echo "hermes: config.yaml missing or not a mapping; skipping model override" >&2
        fi
      '';

  # hermes credential source: upsert the gateway master key and the two
  # subscription backend keys into ~/.hermes/.env (hermes loads that file
  # into the process env at startup; the custom_providers entries above
  # reference the vars through key_env). Same source as every other key file
  # on this machine: the OPENAI_API_KEYS agenix secret (config.opencode.envFile,
  # falling back to the system path), so a rotation reaches hermes on the
  # next switch too. Only the three managed vars are touched; other lines
  # (hermes auth's own entries, e.g. DEEPSEEK_API_KEY) stay verbatim.
  # Freshness: every hermes CLI run loads the file at startup, but the
  # hermes-gateway service is hermes' own unit (not HM-managed), so it sees
  # new or rotated values only after its next restart.
  home.activation.writeHermesEnv = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    # Wrapped in $DRY_RUN_CMD like writeHermesConfig, so a dry activation
    # touches nothing under ~/.hermes. (The key-file materialization in
    # users/opencode.nix deliberately stays unwrapped; this file follows the
    # wrapped convention.)
    $DRY_RUN_CMD ${pkgs.python3}/bin/python3 - "${config.home.homeDirectory}" '${config.opencode.envFile}' <<'PYEOF'
    import json, os, sys

    home = sys.argv[1]
    # expandvars so an agenix $XDG_RUNTIME_DIR/... path resolves from the
    # activation environment (same convention as setupOpenCodeKeys).
    candidates = [os.path.expandvars(p) for p in (sys.argv[2], "/etc/secrets/opencode-keys.env") if p]
    envfile = next((p for p in candidates if p and os.path.exists(p)), None)
    env_path = os.path.join(home, ".hermes", ".env")
    # secret URL -> env var name (both Z.AI spellings hold the same plan key;
    # see the mapping in users/opencode.nix).
    mapping = {
        "http://server-nike:4000/v1": "LITELLM_MASTER_KEY",
        "https://api.z.ai/api/paas/v4/": "ZAI_CODING_API_KEY",
        "https://api.z.ai/api/coding/paas/v4": "ZAI_CODING_API_KEY",
        "https://api.kimi.com/coding/v1": "KIMI_CODE_API_KEY",
        "https://api.deepseek.com": "DEEPSEEK_API_KEY",
    }
    managed = set(mapping.values())
    if envfile is None:
        print("hermes: no key source found (%s); skipping .env update" % ", ".join(candidates))
        sys.exit(0)
    try:
        with open(envfile) as fh:
            _, _, payload = fh.read().partition("=")
        keys = json.loads(payload.strip())
    except Exception as exc:
        print(f"hermes: failed to parse {envfile}: {exc}; leaving .env untouched", file=sys.stderr)
        sys.exit(0)
    values = {}
    for url, var in mapping.items():
        key = keys.get(url)
        if key:
            values[var] = key
    missing = sorted(managed - set(values))
    if missing:
        print(f"hermes: no secret key for {', '.join(missing)}; those vars not written")
    # Keep unmanaged lines in order (blank lines are dropped); managed ones
    # move to the end, upserted.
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

  # LibreOffice MCP extension (packages/libreoffice-mcp): an MCP server runs
  # inside the open LibreOffice window on https://localhost:8765/mcp (the
  # default port; aeiuno uses 8766 so parallel sessions cannot attach to each
  # other's documents), so agents edit the document the user is looking at.
  # Registered in users/opencode.nix.
  libreofficeMcp.enable = true;
  # Same build as the app in home.packages (libreoffice-qt6, not pkgs.libreoffice
  # default): `unopkg` must come from the LibreOffice that actually runs, so the
  # extension registers into the profile that build reads.
  libreofficeMcp.libreoffice = pkgs.libreoffice-qt6;

  # opencode Desktop: the GUI of the opencode v2 line, next to the `opencode`
  # CLI in home.packages below. Both read ~/.config/opencode; the desktop app
  # runs its own bundled agent server.
  opencode-desktop.enable = true;

  # REA: reverse-engineering MCP server + CLI (packages/rea/home.nix) and the
  # "reverse-engineer-anything" agent skill.
  rea.enable = true;

  # herdr (packages/herdr/home.nix): terminal multiplexer / runtime for coding
  # agents, plus its agent skill and the integrations for the agents installed
  # here (opencode, pi, hermes) — those `herdr integration install` runs happen
  # at activation, see the module.
  herdr.enable = true;
  orca.server = lib.mkIf (isP16 || isNike) {
    enable = true;
    # No Tailscale address pinned: the launcher derives it at start.
  };

  # Laya is gone entirely: package, flake output, home/nixos modules, the
  # laya-mcp user service and the (gated) opencode MCP entry all removed. It was
  # disabled since 2026-09-28, and Unsloth Studio's Decision API already serves
  # the same System One shape locally — POST /v1/systemone and the
  # /mcp/decisions MCP mount, the latter registering as opencode's `systemone`
  # server — so a second engine with its own checkpoint, venv and port had
  # nothing left to add. Recoverable from git if it is ever wanted back.

  # CLM is gone entirely: package, flake output, module and service units all
  # removed. Unsloth Studio's Decision API serves the same System 1 shape
  # locally — POST /v1/systemone plus the /mcp/decisions MCP mount — and runs
  # the model on CPU, so a separate stack (Qwen3-8B pooling encoder wanting
  # ~17 GB of VRAM on top of Strata and Studio, plus a 75 MB head on
  # clm-serve) had nothing left to add here. It was never provisioned either:
  # no ~/.local/share/clm venv ever existed, so both units sat installed and
  # inactive. Recoverable from git if the engine is ever wanted back.

  # Unsloth Studio, on the four hosts that run local inference (laptop-p16,
  # laptop-hera, laptop-xps, server-nike — desktop-leto sets enable = false):
  # the local inference UI/API and — the reason it left its laptop-p16-only gate
  # — the Decision API, which serves open System One models (Laya, ...) on a
  # TypeSafe-compatible /v1/systemone. This is the local decisional endpoint:
  # the opencode `systemone` MCP reaches it through the native /mcp/decisions
  # mount, and the systemone plugin (llm-harness-plugins/systemone) posts its
  # packaged judgments to /v1/systemone. Its model and device live in Studio's DB
  # panel, not here; that module's header records why the env overrides are
  # deliberately unset.
  # ONE instance per machine: Studio installs per-user into $HOME and binds
  # :8888, so aeiuno does not enable it — her opencode reaches the same
  # localhost endpoint. desktop-leto sets enable = false. The hosts set
  # users.users.nicky.linger = true because Studio is a user service and only
  # lingering keeps the API up after logout (it also keeps nicky's other user
  # units running: agenix, flatpak-install, nestor-mount, the user timers).
  unsloth-studio.enable = true;
  # Container backend, on every host that runs Studio (packages/unsloth-studio/
  # container.nix): Studio is built for a normal Linux userland — its installer,
  # in-place llama.cpp rebuilds, audio/image engine swaps and self-update all
  # assume one — so the upstream image under rootless podman is the supported
  # path, and the native install.sh backend (backend = "native") stays available
  # as the fallback for a host that cannot run it. /data holds the graphroot and
  # the model data (environments/family-host.nix tmpfiles, created only while
  # Studio is enabled): /data is a separate LUKS+btrfs volume on laptop-p16,
  # laptop-hera, server-nike and desktop-leto, and a plain root-disk directory on
  # laptop-xps, which has no second drive.
  unsloth-studio.backend = "container";
  unsloth-studio.podmanStorageRoot = "/data/containers/nicky";
  unsloth-studio.dataDir = "/data/unsloth";
  # GPU passthrough only where the card is at or above the image's sm_75
  # (Turing) floor: laptop-p16's A3000 (sm_86) and server-nike's RTX 3060
  # (sm_86), with the CDI spec from hardware.nvidia-container-toolkit.
  # laptop-hera's GTX 1050 Ti is Pascal (sm_61) — the image's entrypoint
  # exits 1 when it sees such a card — and laptop-xps has no NVIDIA card at
  # all; both run the image in CPU mode.
  unsloth-studio.gpu = isP16 || isNike;
  # Inference hosts only: publish the port beyond loopback so the other
  # inference host / the LAN / the tailnet can reach the UI and API (the host
  # firewall scopes the exposure, see hosts/<host>/<host>.nix). The other hosts
  # keep the loopback-only publish.
  unsloth-studio.host = lib.mkIf (isP16 || isNike) "0.0.0.0";

  # Unsloth Studio needs $STRATA_API_KEY for the handoff script (see
  # handoff.nix).  The unsloth-studio module doesn't import the strata module
  # so it can't reference config.strata.apiKey directly: we write a shared
  # env-file via home.activation and read it from systemd here.
  # The leading dash makes it optional: if the file is missing (first boot
  # before activation), systemd skips it instead of failing the unit.
  # Gated as a whole attribute, not at the leaf: home-manager writes a unit file for
  # every key in systemd.user.services (buildService in modules/systemd.nix emits one
  # unconditionally), and it drops only the *sections* whose fields are all null or
  # empty. A leaf gate therefore leaves an unsloth-studio.service file with no
  # [Service] section on a host where Studio is off (desktop-leto): nothing wants it,
  # and any unit naming it in Wants/After gets a unit with no start command. Gating
  # the attribute makes the key absent, so no file is written.
  systemd.user.services.unsloth-studio = lib.mkIf config.unsloth-studio.enable {
    Service.EnvironmentFile = [ "-${config.home.homeDirectory}/.config/strata/api-key.env" ];
  };

  # Only the CachyOS install has the distro podman: there it shares conmon,
  # netavark and the CDI spec with the `podman` in the shell. On NixOS the
  # module's default (pkgs.podman) is used.
  unsloth-studio.podman = lib.mkIf (isCachyOS && isP16) "/usr/bin/podman";
  # On the Strata host, free the card before Studio allocates (packages/
  # unsloth-studio/handoff.nix). The helper is a host script, so it serves both
  # backends; the in-load half of the handoff (LLAMA_SERVER_PATH) is native-only,
  # because inside the container llama.cpp is baked into the image.
  unsloth-studio.strataGpuHandoff = isP16 || isNike;

  # Strata (Qwen3.8-Flash-Next 125B MoE inference, OpenAI/Anthropic API on
  # localhost). Both inference hosts qualify on the card: laptop-p16's RTX A3000
  # 12GB and server-nike's RTX 3060 12GB are sm_86, and both have the RAM for the
  # expert arena (128 GiB and 94 GiB). server-nike ran the same model line before
  # 2026-11-19 — its own settings.json calibration records 39.4 tok/s on
  # swift-1.5-iq3_xxs at 131072 context. Each host serves its own :8080; the
  # LiteLLM proxy (services/litellm-proxy.nix) is the single place that decides
  # which host the shared ranks point at. `dataOnDataVolume` keeps the model files
  # on /data (laptop-p16 only, see below).
  #
  # Upstream 0.2.23: engine/Control 0.1.70. The Hy4-Flash shape engine is a
  # separate component fetched on demand; the Qwen 125B keeps the engine this
  # package builds. Still the 0.2.17 defaults: route-tail-skip OFF, 17 GB RAM free.
  # The engine is an upstream engine component (versioned, per-file manifest)
  # built in the Nix store — the app and the Terminal are version-locked together.
  # All engine tuning (context, KV format, rope scaling, PCIe fraction, pool
  # workers, adapt-every, spec-min-p) is left to `strata --setup` at runtime.
  # Nix manages only service lifecycle: start/stop, GPU handoff, deployment layout.
  strata = lib.mkIf (isP16 || isNike) {
    enable = true;
    # Shape engines: all Qwen4 geometry headers, plus the three custom shapes.
    # No manual engine switching needed — `strata launch` picks the right
    # component based on the model's feed family.
    #
    # Qwen4 geometries (geometry headers):
    #   q4_lite  compact (~7 GB VRAM) — fits on every supported GPU
    #   q4_mid   medium (~12 GB VRAM) — fits on 12+ GB GPUs
    #   q4_big   large (~18 GB VRAM) — fits on 24 GB+ GPUs
    #   q4_deep  deep (~28 GB VRAM) — fits on 30 GB+ GPUs
    #
    # Custom shapes (separate CMake builds):
    #   hy4      Hy4-Flash — Tencent Hy4 shape engine (strata-hy4)
    #   inkling2 Inkling-2-Mini — Project Maya engine (strata-inkling)
    #   ling32   Ling-3.2-Air — inclusionAI Ling engine (strata-ling32)
    shapeEngines = [
      "q4_lite"
      "q4_mid"
      "q4_big"
      "q4_deep"
    ];
    buildHy4 = true;
    buildInkling = true;
    buildLing32 = true;
    # Reachable beyond loopback (the other inference host, the LAN, the
    # tailnet); the host firewall scopes it to private ranges (see
    # hosts/<host>/<host>.nix). The server's Host-header check still guards
    # non-localhost names - see allowedHosts below.
    host = "0.0.0.0";
    # Keep the engine resident far longer than the 5-minute default: a reload
    # puts the weights back before decode can start, and an idle window shorter
    # than the reload costs that stall on every gap longer than the window.
    # - server-nike: reload ~116 s (39.97 GiB of experts at 0.51 GiB/s,
    #   measured 2026-11-22), so 900 s pays off up to 15-minute gaps.
    # - laptop-p16: the same reload takes ~869 s (2026-11-22): the 70 GiB of
    #   model files read from the /data NVMe at ~50-120 MB/s, and the 24 GiB of
    #   mlocked model pages must be resident in a machine that has ~4 GiB free.
    #   At 900 s almost every gap over 15 minutes costs a 14-minute load that
    #   no client timeout can wait for, so hold the ~55 GB for the hour: 3600 s.
    idleUnloadSeconds = if isP16 then 3600 else 900;
    # The picture reader is built and shipped (visionEncoder), so `strata launch`
    # asks the images question and either answer works instead of failing on a
    # package without the binary. Answer it in the run config, not here: on this
    # 12 GB card images cost ~35 -> ~22 tok/s. Shipping the encoder costs disk
    # only until a model uses it.
    visionEncoder = true;
    # The desktop app (upstream AppImage): shares the models below and can
    # either load one with its own engine or use the API of a running server -
    # e.g. add http://127.0.0.1:8080/v1 as a custom connection. Nothing is
    # stopped on launch (stopServerOnLaunch) for that reason.
    desktop.enable = true;
    # The other half of the Studio handoff (packages/unsloth-studio/home.nix
    # frees the card FROM Strata FOR Studio; these free it FROM Studio FOR
    # Strata). Naming a Strata model while Studio holds the card must not end
    # in a failed cudaMalloc: beforeLoad asks Studio to unload its own model
    # first, and minFreeVramMib is the backstop that refuses the load (503 +
    # Retry-After) if VRAM is still short after the hook. idleUnloadSeconds
    # above is 3600 on laptop-p16 and 900 on server-nike, so Strata holds the
    # card deliberately long - a Studio turn
    # inside that window is exactly the case this covers.
    minFreeVramMib = 8000;
    # The Studio container reaches Strata through pasta's host loopback
    # (packages/unsloth-studio/container.nix, option hostLoopback), so requests
    # arrive with this Host header. Strata 403s anything but localhost otherwise
    # (DNS-rebinding protection). On the tailnet, the MagicDNS domain covers
    # access by name over Tailscale (<node>.bee-blues.ts.net); on the LAN,
    # short hostnames resolve locally and also pass the check. IP addresses
    # and the host's own name pass the check without an entry.
    allowedHosts = [
      "host.containers.internal"
      "169.254.1.2"
    ];
    beforeLoad = "${config.home.homeDirectory}/.local/bin/unsloth-studio-unload.sh";
    apiKey = "strata";
    # Force the service to serve this declarative config so the UI cannot
    # overwrite the API key (the UI writes into the run config, which then
    # overrides the env var). The path must be absolute: systemd does not
    # expand $HOME in an Environment= value, and strata-server then reports
    # "is not a file - ignored" and serves the newest `strata launch` config
    # instead (measured on both hosts, 2026-12-09).
    defaultConfig = "${config.home.homeDirectory}/.config/strata/run.json";
    # The declarative run config is installed by the file below. It must
    # match what `strata launch` writes, except `api_key` is always "strata"
    # so the UI cannot generate a random key and break the proxy.
    # Store everything Strata reads and writes on the /data volume: the
    # runtime tree (~/.local/share/strata -> /data/strata) and the model files
    # (~/.local/share/Strata-data -> /data/Strata-data). The activation moves
    # each tree and symlinks it back, so the data_dir in ~/.config/strata/
    # settings.json and the absolute --native/--pack/--mtp paths in every
    # strata-*.json keep resolving unchanged, and a fresh setup downloads to
    # /data. The first run stops strata.service for the copy: 116 GiB takes
    # ~10 min at 200 MB/s (~5 min at 400 MB/s, ~21 min at 100 MB/s), so run
    # the rebuild from a terminal, not from a chat session that is using the
    # model.
    # laptop-p16 only: server-nike keeps both trees on its home partition (its
    # ~167 GB of models already live there, and /home has 1.5 TB free). Set this
    # to true on nike to move them to /data/strata and /data/Strata-data.
    dataOnDataVolume = isP16;
  };

  # Kintsugi-27B (Qwen3.8-27B at 2.47 bits, EXL3 trellis format): disabled
  # everywhere on both inference hosts. Strata (125B MoE at ~30+ tok/s) is
  # faster and stronger; Unsloth Studio provides its own 125B and 32B models.
  # The EXL3 trellis quantization requires the Kintsugi bundle's engine binary,
  # which is not served by Unsloth Studio or Strata. Kintsugi is disabled
  # because the only model it serves (27B) is outclassed by Strata's 125B MoE.
  # Recoverable from git if a stronger EXL3 model ever appears.
  # Enable the shared developer tools (neovim, vscode, direnv, etc.)
  # LiteLLM proxy: rank gateway on laptop-p16 only, CachyOS variant.
  # NixOS hosts (server-nike, future laptop-p16) use the system module.
  # Forward to server-nike's proxy first (central spend log + metrics) and fall
  # back to the local deployments when server-nike is unreachable.
  litellm-proxy.enable = isP16 && isCachyOS;
  # Empty unless the service runs, so the helper's guard is only exercised on
  # hosts that actually start the proxy.
  litellm-proxy.delegateProxyBaseURL =
    if isP16 && isCachyOS then "http://server-nike:4000/v1" else "";

  commonHm.enableDeveloperTools = true;

  # Home Manager needs a bit of information about you and the paths it should
  # manage.
  home.username = "nicky";
  home.homeDirectory = "/home/nicky";

  # The home.packages option allows you to install Nix packages into your
  # environment.
  home.packages = with pkgs; [
    # # Adds the 'hello' command to your environment. It prints a friendly
    # # "Hello, world!" when run.
    # pkgs.hello

    # PostgreSQL 18 client (psql, pg_dump, pgcli's backend). Ungated on purpose:
    # nicky connects to the system cluster on the four hosts that run it
    # (`services/postgresql.nix`, whose psql is the server's own package and is
    # absent where no cluster runs), and on desktop-leto - cluster off since
    # 2026-12-05 (`roles.postgres.enable = false`,
    # ops/plans/2026-12-04-desktop-leto-data-volume.md) - this line is the only
    # thing that keeps `psql -h ...` and `~/.pgpass` (the activation below) usable
    # at all. Two sites install this package: this one, ungated, and
    # packages/litellm-proxy/home.nix:969 inside that module's own `cfg.enable`
    # gate, where the proxy's backend is a *user*-level PostgreSQL and needs the
    # server binaries (laptop-p16 under CachyOS; users/nicky/nicky-hm.nix gates its
    # postgres user units on the same flag). Everywhere that module does not
    # evaluate, this line is the client.
    postgresql_18

    charis # SIL Charis, a serif font recommended for readability
    stix-two # STIX Two, a Unicode font covering scientific and mathematical notation

    # # It is sometimes useful to fine-tune packages, for example, by applying
    # # overrides. You can do that directly here, just don't forget the
    # # parentheses. Maybe you want to install Nerd Fonts with a limited number of
    # # fonts?
    # (pkgs.nerdfonts.override { fonts = [ "FantasqueSansMono" ]; })

    # # You can also create simple shell scripts directly inside your
    # # configuration. For example, this adds a command 'my-hello' to your
    # # environment:
    # (pkgs.writeShellScriptBin "my-hello" ''
    #   echo "Hello, ${config.home.username}!"
    # '')

    bun
    bat
    digikam # photo management / organizer
    fd
    jq
    lsd
    netcat
    nil # Nix Language Server
    ripgrep
    tree # Command to produce a depth indented directory listing
    typst # New markup-based typesetting system that is powerful and easy to learn
    jetbrains-toolbox # JetBrains IDEs (IntelliJ, PyCharm, ...) via Toolbox
    netbeans # Apache NetBeans IDE (Java, PHP, C/C++); latest from unstable (overlays/ai-unstable.nix)
    typstyle # Format your typst source code
    yq
    yed

    git-lfs
    gh

    (pkgs.callPackage ../../packages/masterpdfeditor { })
    obsidian

    languagetool
    opencode
    pi-coding-agent
    hermes-agent
    magpie
    deepseek-harness
    freehand
    dial # local-first sandboxed coding agent harness (overlays/ai-unstable.nix)

    jdk25 # Java 25
    elan # Lean theorem prover version manager

    rclone # Used to mount nestor shares
    # fuse3 is deliberately NOT in home.packages. It is not needed: the
    # nestor-mount unit below names the privileged helper directly, and each OS
    # already ships one — NixOS from programs.fuse (on by default, setuid
    # wrappers in /run/wrappers/bin, which PAM puts *first* in PATH) and
    # CachyOS from the pacman fuse3 (/usr/bin/fusermount3, setuid root). A Nix
    # store fusermount3 can never be setuid, and on CachyOS
    # ~/.nix-profile/bin precedes /usr/bin in PATH, so `fusermount3` resolved
    # to it and every unmount failed with EPERM. That is what shredded the
    # Firefox profiles on 2026-12-13, when profile-sync-daemon 8.0 switched to
    # fuse-overlayfs and could no longer unmount its overlays.

    quarto
    # panache

    jbang

    # Merged from the previous nicky-hm.nix config
    amarok
    anki-bin
    (aspellWithDicts (
      dicts: with dicts; [
        en
        en-computers
        en-science
        de
        fr
        nl
        wa
      ]
    )) # for emacs
    audacious
    audacious-plugins
    audacity
    bottles
    calibre
    cobang # QR code scanner desktop app for Linux
    conda # Conda is a package manager for Python
    curlFull
    devbox
    fdk_aac # A high-quality implementation of the AAC codec from Android
    fdk-aac-encoder # Command line encoder frontend for libfdk-aac encoder
    flatpak
    freac
    fsearch
    gimp
    gnome-disk-utility
    gnome-software
    gparted
    hunspellDicts.fr-any
    hunspellDicts.en_US-large
    hunspellDicts.en_GB-large
    hunspellDicts.de_DE
    inkscape-with-extensions
    kdePackages.dolphin
    kdePackages.elisa
    kdePackages.filelight
    kdePackages.gwenview
    kdePackages.kalk
    kdePackages.kate
    kdePackages.okular
    # KDE mini-games: adults get them natively, kids via gated flatpak
    # (apps.flatpak.apps) — never both for the same user (see games/games.nix).
    kdePackages.granatier
    kdePackages.katomic
    kdePackages.kblocks
    kdePackages.kbreakout
    kdePackages.kdiamond
    kdePackages.kmahjongg
    kdePackages.kmines
    kdePackages.kpat
    kdePackages.kshisen
    kdePackages.ksudoku
    keepassxc
    kid3-qt # A simple and powerful audio tag editor
    kodi
    krita
    gnuplot # Command-line plotter for computed numbers (functions, data)
    # Qt6/KDE build of the same 25.8.5.2: the plain `libreoffice` ships only the
    # gen+gtk3 VCL plugins, so on this Wayland/KDE session it reads the user's
    # dark GTK theme (adw-gtk3-dark) even though Plasma is BreezeLight, and its
    # "Application Colors = Automatic" then resolves to dark. The qt6 build has
    # --enable-qt6, follows the Plasma colour scheme, and keeps native Wayland +
    # KDE dialogs. libreofficeMcp.libreoffice must match it (see below).
    libreoffice-qt6
    lua
    lutris
    mastodon
    maxima # Computer algebra system: integrate, solve, limit, sum, ODEs (CLI `maxima`)
    meld # Visual diff and merge tool
    mousai # Identify any songs in seconds
    musescore
    pantheon.sideload
    pdfstudioviewer # Easy to use, full-featured PDF viewing software.
    plantuml
    podman-desktop
    powershell # Powerful cross-platform (Windows, Linux, and macOS) shell and scripting language based on .NET
    qalculate-qt
    recoll
    scrcpy
    scribus
    signal-desktop
    speechd # speech-dispatcher, useful for Firefox
    szyszka # A simple but powerful and fast bulk file renamer
    thunderbird
    tinymist # Integrated language service for Typst
    tuner
    vlc # native media player (parents only; kids use the gated flatpak)
    libmicrodns # for playing from VLC onto ChromeCast
    protobuf # for playing from VLC onto ChromeCast
    whitesur-gtk-theme
    catfish
    zeal # Simple offline API documentation browser.
    zoom-us
    zotero

    tresoritFHS
  ];
  home.file.".npmrc".text = ''
    prefix=${config.home.homeDirectory}/.npm-global
  '';

  # Add local bin, npm global bin, and elan to PATH
  home.sessionPath = [
    "$HOME/.local/bin"
    "$HOME/.elan/bin"
    "$HOME/.npm-global/bin"
  ];

  home.activation.setupTresorit = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        # Install Tresorit if not already installed. The installer is fetched
        # by Nix at build time (pinned hash) instead of downloaded from a
        # mutable URL at activation: reproducible, MITM-proof, and it does not
        # silently change between switches. It is copied to a private temp file
        # (never a predictable /tmp path a local user could pre-create), and a
        # failure only warns instead of aborting the whole switch.
        TRESORIT_INSTALLER=${
          pkgs.fetchurl {
            url = "https://installer.tresorit.com/tresorit_installer.run";
            sha256 = "106h54na02x27qx0m8qspk9iivp00x25dywki6gibxx7y9qrv8vi";
          }
        }
        if [ ! -f "$HOME/.local/share/tresorit/tresorit" ]; then
          echo "Installing Tresorit..."
          installer=$(${pkgs.coreutils}/bin/mktemp)
          $DRY_RUN_CMD ${pkgs.coreutils}/bin/cp "$TRESORIT_INSTALLER" "$installer"
          $DRY_RUN_CMD ${pkgs.coreutils}/bin/chmod +x "$installer"
          if ! $DRY_RUN_CMD "$installer" --target "$HOME/.local/share/tresorit" --noexec; then
            echo "setupTresorit: installer failed; leaving Tresorit uninstalled" >&2
          fi
          $DRY_RUN_CMD ${pkgs.coreutils}/bin/rm -f "$installer"
        fi

        # Create desktop file in applications directory
        DESKTOP_FILE="$HOME/.local/share/applications/tresorit-fhs.desktop"
        $DRY_RUN_CMD ${pkgs.coreutils}/bin/mkdir -p "$(dirname "$DESKTOP_FILE")"
        if [ -f "$DESKTOP_FILE" ]; then
          $DRY_RUN_CMD ${pkgs.coreutils}/bin/rm -f "$DESKTOP_FILE"
        fi
        $DRY_RUN_CMD cat > "$DESKTOP_FILE" <<EOF
    [Desktop Entry]
    Version=1.0
    Type=Application
    Name=Tresorit FHS
    Comment=Secure cloud storage
    Exec=${config.home.homeDirectory}/.local/share/tresorit/tresorit_fhs_launcher.sh
    Icon=tresorit
    Terminal=false
    Categories=Network;
    EOF

        # Disable Tresorit's broken autostart config
        if [ -f "$HOME/.config/autostart/tresorit.desktop" ]; then
          $DRY_RUN_CMD mv "$HOME/.config/autostart/tresorit.desktop" "$HOME/.config/autostart/tresorit.desktop.bk"
          $DRY_RUN_CMD sed -i 's/^/# /' "$HOME/.config/autostart/tresorit.desktop.bk"
        fi

        # Set up autostart for FHS version
        AUTOSTART_FILE="$HOME/.config/autostart/tresorit-fhs.desktop"
        $DRY_RUN_CMD ${pkgs.coreutils}/bin/mkdir -p "$(dirname "$AUTOSTART_FILE")"
        if [ -f "$AUTOSTART_FILE" ]; then
          $DRY_RUN_CMD ${pkgs.coreutils}/bin/rm -f "$AUTOSTART_FILE"
        fi
        $DRY_RUN_CMD cat > "$AUTOSTART_FILE" <<EOF
    [Desktop Entry]
    Version=1.0
    Type=Application
    Name=Tresorit FHS
    Comment=Secure cloud storage
    Exec=${config.home.homeDirectory}/.local/share/tresorit/tresorit_fhs_launcher.sh
    Icon=tresorit
    Terminal=false
    Categories=Network;
    EOF
  '';

  # CachyOS: the Strata engine needs a 2 MiB hugetlb pool covering its whole
  # ~40 GiB arena, and an unlimited RLIMIT_MEMLOCK for the systemd user manager
  # (the strata unit's LimitMEMLOCK=infinity is capped at the manager's 8 MiB
  # otherwise). Both live in /etc, which home-manager cannot write. Apply the
  # bundled installer, but only non-interactively (`sudo -n`) so `home-manager
  # switch` never blocks: run `sudo -v` beforehand to have it applied, else it
  # prints the one command. The future NixOS install uses hosts/laptop-p16/
  # instead and never runs this (isCachyOS is false there).
  home.activation.strataHostTuning = lib.mkIf (isP16 && isCachyOS) (
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      # Activation scripts run in a restricted environment; make sure sudo is
      # available (it lives on the system PATH, not in the Nix store).
      export PATH="/usr/bin:/usr/sbin:$PATH"
      setup=${../../hosts/laptop-p16/cachyos}
      if [ "$(cat /proc/sys/vm/nr_hugepages 2>/dev/null || echo 0)" -lt 20480 ] \
         || [ ! -e /etc/systemd/system/user@.service.d/99-strata-memlock.conf ]; then
        if sudo -n true 2>/dev/null; then
          $DRY_RUN_CMD sudo "$setup/install.sh"
        else
          echo "strata: host tuning not installed; run once: sudo $setup/install.sh" >&2
        fi
      fi
    ''
  );

  # Home Manager is pretty good at managing dotfiles. The primary way to manage
  # plain files is through 'home.file'.
  home.file = {
    # Tresorit FHS launcher script
    ".local/share/tresorit/tresorit_fhs_launcher.sh" = {
      executable = true;
      text = ''
        #!/usr/bin/env bash
        ${tresoritFHS}/bin/tresorit-fhs -c "${config.home.homeDirectory}/.local/share/tresorit/tresorit --hidden" > ${config.home.homeDirectory}/.local/share/tresorit/fhs.log 2>&1 &
      '';
    };
  };

  # Home Manager can also manage your environment variables through
  # 'home.sessionVariables'. These will be explicitly sourced when using a
  # shell provided by Home Manager. If you don't want to manage your shell
  # through Home Manager then you have to manually source 'hm-session-vars.sh'
  # located at either
  #
  #  ~/.nix-profile/etc/profile.d/hm-session-vars.sh
  #
  # or
  #
  #  ~/.local/state/nix/profiles/profile/etc/profile.d/hm-session-vars.sh
  #
  # or
  #
  #  /etc/profiles/per-user/nicky/etc/profile.d/hm-session-vars.sh
  #
  home.sessionVariables = {
    MOZ_ENABLE_WAYLAND = "1"; # for Firefox in Wayland sessions
    # Personal API keys (ZAI_CODING_PLAN_API_KEY, DEEPSEEK_API_KEY) are sourced
    # at shell init from the agenix-decrypted file (see programs.zsh.initContent).
    # Pretty man pages via bat: strips the raw formatting and syntax-highlights
    # the man source. `-l man` tells bat the language, `-p` plain (no header).
    MANPAGER = "sh -c 'col -bx | bat -l man -p'";
    # Strata API key: exported so `strata launch` uses it instead of generating
    # a random one (accessed via $STRATA_API_KEY) and so the user can echo it.
    STRATA_API_KEY = "${config.strata.apiKey}";
  };
  home.shellAliases = { };

  # Shared env-file for Unsloth Studio services: they can't reference
  # config.strata.apiKey directly (the unsloth-studio module doesn't import
  # the strata module), so we write a file here and the services read it via
  # EnvironmentFile=.  The handoff scripts use $STRATA_API_KEY.
  home.activation.strataApiKeyFile = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    mkdir -p "$HOME/.config/strata"
    printf 'STRATA_API_KEY=%s\n' '${config.strata.apiKey}' > "$HOME/.config/strata/api-key.env"
    chmod 0600 "$HOME/.config/strata/api-key.env"
  '';

  # Declarative Strata run config — the file `strata-server` serves on both
  # inference hosts (strata.defaultConfig below). The UI saves a random API
  # key on every change, breaking the proxy; api_key is always "strata" here.
  #
  # One model per instance. server-nike serves swift-1.5-iq3_s across both
  # RTX 3060 cards (layer split), and its 48 GiB hugepage pool covers that
  # model's 46.84 GiB expert arena. laptop-p16 keeps swift-1.5-iq3_xxs: RAM
  # is the scarce resource there, and an IQ3_S run misses the arena (see
  # hosts/laptop-p16/laptop-p16.nix). The two hosts therefore serve different
  # quants behind the same proxy ranks.
  #
  # The vision "exe" carries an engine version in its path; the server
  # re-points it at the installed component on every start
  # (serve/server_parts/http_api.py:739, with_current_reader), so the version
  # written here only has to name the engine folder it was written against.
  home.file.".config/strata/run.json" = {
    text = (import ../../lib).jsonFile (
      let
        strataData =
          if isP16 then "/data/Strata-data" else "${config.home.homeDirectory}/.local/share/Strata-data";
        strataRuntime =
          if isP16 then "/data/strata" else "${config.home.homeDirectory}/.local/share/strata";
        strataModel =
          if isNike then
            {
              name = "swift-1.5-iq3_s";
              pack = "swift-iq3_s";
              dir = "swift-IQ3_S";
              file = "Swift-Qwen3.8-Flash-Next-GSQ-RCO-IQ3_S-00001-of-00002.gguf";
              log = "iq3_s-256k.engine.log";
            }
          else
            {
              name = "swift-1.5-iq3_xxs";
              pack = "swift-iq3_xxs";
              dir = "swift-IQ3_XXS";
              file = "Swift-Qwen3.8-Flash-Next-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf";
              log = "iq3_xxs-256k.engine.log";
            };
        strataModelFile = "${strataData}/models/${strataModel.dir}/${strataModel.file}";
        strataArgs = [
          "--pack"
          "${strataData}/packs/${strataModel.pack}"
          "--native"
          strataModelFile
          "--ple-gguf"
          strataModelFile
          "--expert-profile"
          "${strataRuntime}/data/expert-profile.bin"
          "--expert-cache"
          "auto"
          "--prefill"
          "auto"
          "--spec"
          "4"
          "--spec-min-p"
          "0.5"
          "--mtp"
          "${strataData}/mtp/rt"
          "--max-context"
          "262144"
          "--kv"
          "int8"
        ]
        # What `strata launch` wrote on laptop-p16, and what its live engine
        # receives (verified on the engine cmdline). server-nike's engine
        # runs without these two flags.
        ++ lib.optionals isP16 [
          "--ple-io"
          "ram"
        ]
        ++ [
          "--kv-resident"
          "32768"
          "--vision"
        ]
        ++ lib.optionals isP16 [ "--prompt-cache-tail" ];
      in
      {
        exe = "component:strata-engine";
        args = strataArgs;
        cwd = strataRuntime;
        tokenizer = "${strataData}/packs/${strataModel.pack}/tokenizer";
        model_name = strataModel.name;
        log = "${config.home.homeDirectory}/.local/state/strata/launch/${strataModel.log}";
        lib_dirs = [ ];
        port = 8080;
        # server-nike splits the model across both cards. gpu_roles keeps the
        # launch UI's choice: card 0 takes the first layers, card 1 is Main and
        # is staged last. laptop-p16 serves from its single card; every other
        # host keeps the one-card default (this file is inert there, but the
        # value stays host-neutral like the original).
        gpu =
          if isNike then
            [
              0
              1
            ]
          else
            0;
        gpus_asked = true;
        vision = {
          exe = "${config.home.homeDirectory}/.local/share/strata/components/engine/0.1.81-linux-x86_64-cuda/strata-vision";
          mmproj = "${strataData}/models/mmproj-Swift-Qwen3.8-Flash-Next-BF16.gguf";
          model = strataModelFile;
          gpu = false;
          max_tokens = 300;
          threads = if isNike then 16 else 12;
        };
        api_monitor = true;
        idle_unload_s = 0;
        env = {
          STRATA_ADAPT_OVERLAP = "0";
        };
        # args_written and args_derived record what `strata --setup` last wrote;
        # they carry the same engine arguments.
        args_written = strataArgs;
        args_derived = strataArgs;
        api_key = config.strata.apiKey; # always "strata"
        open_browser = false;
      }
      // lib.optionalAttrs isNike {
        gpu_roles = {
          "0" = "helper";
          "1" = "main";
        };
        gpu_order = "as_given";
        layer_split = "auto";
      }
    );
  };

  # agenix (home-manager module): decrypt nicky's personal API keys at activation
  # to $XDG_RUNTIME_DIR/agenix/nicky.nix, then sourced by the shell. The key is
  # ~/.ssh/agenix_nicky, whose public key is the `user-nicky` agenix recipient
  # (see secrets.nix and ssh-keys/users/nicky). ~/.ssh/id_ed25519 is nicky's
  # GitHub SSH identity and is NOT an agenix recipient, so it must not be used
  # here. A missing key fails the build loudly. See secrets-structure/README.md.
  age = {
    identityPaths = [ "/home/nicky/.ssh/agenix_nicky" ];
    secrets."nicky.nix" = {
      file = ../../secrets/nicky.nix.age;
      mode = "0400";
    };
    # Shared LLM provider keys for opencode (OPENAI_API_KEYS JSON), also mounted
    # here so opencode can materialize its per-provider key files on standalone
    # home-manager hosts with no system agenix (CachyOS). See opencode.envFile.
    secrets."opencode-keys.env" = {
      file = ../../secrets/opencode-keys.env.age;
      mode = "0400";
    };
    # PostgreSQL nicky role password — mounted at $XDG_RUNTIME_DIR/agenix/pg-
    # nicky-password so home-manager can wire ~/.pgpass.  The .age file is the
    # same one used by the NixOS service (encrypted to both host keys and the
    # user key).
    secrets."pg-nicky-password" = {
      file = ../../secrets/pg-nicky-password.age;
      mode = "0400";
    };
  };

  # PostgreSQL 18 — user-level database server for the litellm-proxy admin UI.
  # services.postgresql (NixOS module) does not exist in home-manager; instead
  # we install postgresql_18 as a package and manage it via user-level systemd.
  # Provides the PostgreSQL backend that LiteLLM requires for its admin UI
  # (virtual keys, spend tracking, model management pages).
  # (Its binaries are installed by packages/litellm-proxy/home.nix, inside that
  # module's own enable gate — the same host as this gate.)
  #
  # Scope: the host that runs the home-manager proxy, and only there
  # (userPostgresHere = isP16 && isCachyOS). Measured on desktop-leto with the
  # system cluster enabled: ~/.local/share/postgresql/18/logfile ends with
  # "could not bind IPv4 address 127.0.0.1: Address already in use" and
  # "database system is shut down", retried every 5 s by Restart=on-failure,
  # because initdb's default listen_addresses is localhost and the system
  # cluster owns 5432. That log is also the reason the units mattered for this
  # change: disabling the system cluster unblocks a trust-auth server
  # (initdb --auth=trust, so any local process connects as superuser) on a
  # shared family desktop, with linger keeping it up after logout. On the
  # NixOS hosts LiteLLM's database is the system cluster's job, so these units
  # are gated away. The ~/.pgpass activation below is NOT gated: it is a client
  # credential file for the system cluster's nicky role (Datagrip), a file with
  # 0600 that starts no server and stays inert where no cluster runs.

  # These three units are gated as whole attributes (userPostgresHere in the let
  # block), not only on their WantedBy: home-manager writes a unit file for every
  # key in systemd.user.services, so a gate at the leaf leaves an empty unit
  # behind. Gating the attribute means no unit file on the hosts that do not run
  # the home-manager proxy: desktop-leto, laptop-hera, laptop-xps, server-nike,
  # and the NixOS variant of laptop-p16.
  #
  # First-run: initialize PostgreSQL data directory and create the litellm
  # database/role if they don't exist yet.
  systemd.user.services.postgresql-init = lib.mkIf userPostgresHere {
    Unit.Description = "Initialize PostgreSQL 18 data directory and litellm database";
    # No postgresql-setup.service on CachyOS (NixOS-only); this service handles init.
    Install.WantedBy = [ "default.target" ];
    Service = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "postgresql-init" ''
        set -euo pipefail

        PGDATA="${config.home.homeDirectory}/.local/share/postgresql/18"
        PG=${pkgs.postgresql_18}

        mkdir -p "$PGDATA"
        if [ ! -d "$PGDATA/base" ]; then
          echo "Initializing PostgreSQL data directory at $PGDATA" >&2
          "$PG/bin/initdb" --auth=trust -D "$PGDATA"
        fi

        # CachyOS has no /run/postgresql; put the socket in PGDATA.
        echo "unix_socket_directories = '.'" >> "$PGDATA/postgresql.conf"
        export PGHOST="$PGDATA"

        # If the litellm database already exists we are done — do not try to
        # start/stop the server (the postgresql.service may already be running).
        if "$PG/bin/psql" -X -tAc "SELECT 1 FROM pg_database WHERE datname='litellm';" -d postgres 2>/dev/null | grep -q 1; then
          echo "litellm database already exists, skipping init" >&2
          exit 0
        fi

        echo "Creating litellm database/role" >&2
        "$PG/bin/pg_ctl" -D "$PGDATA" -l "$PGDATA/logfile" start
        "$PG/bin/psql" -X -v ON_ERROR_STOP=1 -d postgres \
          -c "CREATE ROLE litellm WITH LOGIN SUPERUSER CREATEDB;"
        "$PG/bin/psql" -X -v ON_ERROR_STOP=1 -d postgres \
          -c "CREATE DATABASE litellm OWNER litellm;"
        "$PG/bin/pg_ctl" -D "$PGDATA" -l "$PGDATA/logfile" stop
        echo "PostgreSQL init complete" >&2
      '';
    };
  };

  # Start and stop PostgreSQL as a user-level systemd service.
  # Runs as the home user (nicky); PostgreSQL does not need its own
  # system user when running under user-level systemd.
  systemd.user.services.postgresql = lib.mkIf userPostgresHere {
    Unit = {
      Description = "PostgreSQL 18 — user-level database server for litellm-proxy";
      After = [ "postgresql-init.service" ];
      # postgresql-setup.service doesn't exist on CachyOS (NixOS-only);
      # we rely on postgresql-init.service for data directory creation.
    };
    Service = {
      ExecStart = pkgs.writeShellScript "postgresql-user-run" ''
        exec ${pkgs.postgresql_18}/bin/postgres -D ${config.home.homeDirectory}/.local/share/postgresql/18
      '';
      ExecStop = pkgs.writeShellScript "postgresql-user-stop" ''
        ${pkgs.postgresql_18}/bin/pg_ctl stop -D ${config.home.homeDirectory}/.local/share/postgresql/18
      '';
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = [ "default.target" ];
  };

  # Set the litellm role password from agenix. Mirrors services/postgresql.nix
  # pattern: run after postgresql-setup so the role exists.
  systemd.user.services.postgresql-set-litellm-password = lib.mkIf userPostgresHere {
    Unit = {
      Description = "Set PostgreSQL litellm role password from agenix secret";
      After = [ "postgresql.service" ];
    };
    Install.WantedBy = [ "default.target" ];
    Service = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "postgresql-set-litellm-password" ''
        set -euo pipefail

        pw_file="$XDG_RUNTIME_DIR/agenix/pg-nicky-password"
        if [ ! -r "$pw_file" ]; then
          echo "postgresql: $pw_file is missing or unreadable - is agenix activated?" >&2
          exit 1
        fi
        pw="$(cat "$pw_file")"

        ${pkgs.postgresql_18}/bin/psql -X -v ON_ERROR_STOP=1 -d postgres \
          -v pw="$pw" \
          -c "ALTER ROLE litellm WITH PASSWORD :'pw';" || true
      '';
    };
  };

  # Wire ~/.pgpass so Datagrip and other IDE clients authenticate over TCP
  # without prompting for a password. The raw secret is mounted at
  # $XDG_RUNTIME_DIR/agenix/pg-nicky-password by the home-manager age block
  # above. Written inside the home.activation directory so $DRY_RUN_CMD is
  # honoured during dry-run.
  #
  # Both spellings of the loopback host are listed: libpq (and pgpass) match
  # the connection string *textually*, not the resolved address, so a client
  # told to connect to "127.0.0.1" will not match a "localhost" entry. IDEs
  # and psql get one or the other depending on how they were configured.
  # Unix-socket connections use peer auth and need no entry at all.
  home.activation.pgpass = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    pw_file="$XDG_RUNTIME_DIR/agenix/pg-nicky-password"
    out="$HOME/.pgpass"
    if [ -f "$pw_file" ]; then
      # $(cat) strips the secret's trailing newline(s) and printf adds exactly
      # one back, so each entry is a single line whether or not the .age
      # payload ends with a newline.
      pw=$($DRY_RUN_CMD ${pkgs.coreutils}/bin/cat "$pw_file")
      {
        $DRY_RUN_CMD printf 'localhost:5432:*:nicky:%s\n' "$pw"
        $DRY_RUN_CMD printf '127.0.0.1:5432:*:nicky:%s\n' "$pw"
      } > "$out"
      $DRY_RUN_CMD ${pkgs.coreutils}/bin/chmod 0600 "$out"
    fi
  '';

  programs = {
    zsh = {
      initContent = ''
        # Unset guard to ensure PATH additions are applied even if
        # hm-session-vars.sh was already sourced (e.g., by .profile)
        unset __HM_SESS_VARS_SOURCED
        . "${config.home.profileDirectory}/etc/profile.d/hm-session-vars.sh"

        # Source agenix-decrypted personal API keys if present (see age.secrets).
        if [ -f "${nickyApiKeysPath}" ]; then
          set -a
          . "${nickyApiKeysPath}"
          set +a
        fi
      '';
    };
    git = {
      enable = true;
      lfs = {
        enable = true;
      };
      # maintenance = {
      #   enable = true;
      # };
      #package = pkgs.git; # The git package to use. Use pkgs.gitFull to gain access to git send-email for instance. # Also for some features related to git-maintenance on git remotes used with ssh.
      settings.user.name = "Yannick Loth";
      settings.user.email = "727881+yannickloth@users.noreply.github.com";
    };
    # Let Home Manager install and manage itself.
    home-manager.enable = true;
    uv = {
      enable = true;
    };
    # Merged from the previous nicky-hm.nix config.
    #
    # CachyOS only skips this: the browser there is the pacman package the
    # desktop entry launches (/usr/lib/firefox/firefox). This Nix firefox
    # tracks the flake's nixpkgs, so it was 160.0.1 while the profiles had
    # already been through 162.0, and because ~/.nix-profile/bin is first in
    # PATH, plain `firefox` refused to start any of them ("you've launched an
    # older version"). NixOS hosts still get it from here.
    #
    # The one policy is installation-wide, not per-user, so on CachyOS it is
    # declared for the pacman browser in hosts/laptop-p16/cachyos/policies.json
    # (installed to /etc/firefox/policies/policies.json), which applies to
    # every profile of every user on the machine.
    firefox = lib.mkIf (!isCachyOS) {
      enable = true;
      configPath = "${config.xdg.configHome}/mozilla/firefox";
      policies = {
        # Pre-98 behavior: opened files go to a temp dir; Downloads only on explicit save.
        StartDownloadsInTempDirectory = true;
      };
    };
  };

  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };

  systemd.user.services = {
    nestor-mount = {
      Unit = {
        Description = "Mount nestor NAS (Tailscale) via Rclone";
        # No After=network-online.target: that unit lives in the system
        # manager and is invisible to user units. Restart=on-failure below
        # retries until Tailscale is up.
      };
      Install = {
        WantedBy = [ "default.target" ];
      };
      Service = {
        # Use full paths to be safe in systemd units
        ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p %h/nestor";
        # The `nestor` rclone remote is not deployed to this host (there is no
        # rclone.conf in ~/.config/rclone, and no agenix secret for it yet), so
        # every start fails with "didn't find section in config file" and
        # Restart=on-failure retried it every 15 s — restart counter 104 on
        # desktop-leto at 16:00 on 2026-12-08. A Condition (not a failed
        # start) makes the unit skip silently until the config exists, and it
        # starts working by itself once the file is there.
        ConditionPathExists = "%h/.config/rclone/rclone.conf";
        ExecStart = ''
          ${pkgs.rclone}/bin/rclone mount nestor:/ /home/${config.home.username}/nestor \
          --vfs-cache-mode writes
        '';
        # Unmounting a FUSE mount needs CAP_SYS_ADMIN, so only the *setuid*
        # helper works: a Nix store fusermount3 is never setuid and fails with
        # EPERM (which silently broke this ExecStop until it was exercised —
        # the unit is gated by ConditionPathExists above). Take the privileged
        # one each OS ships: NixOS wraps it in /run/wrappers/bin, CachyOS has
        # it in /usr/bin.
        ExecStop = "${if isCachyOS then "/usr/bin" else "/run/wrappers/bin"}/fusermount3 -u %h/nestor";
        Restart = "on-failure";
        RestartSec = "15s";
      };
    };

  };

  xdg.configFile."user-dirs.dirs".force = true;

  # XDG dirs live directly inside nicky's syncthing folder (/sync/yannick via
  # the ~/sync symlink), the same layout used for aeiuno (christine), sven and
  # aaron. KDE/Plasma and xdg-user-dirs pick these up; content is synced across
  # the laptops and replicated to nestor.
  xdg.userDirs = {
    createDirectories = false;
    enable = true;
    setSessionVariables = true; # keep legacy default
    desktop = "/home/nicky/sync/yannick/Desktop/";
    documents = "/home/nicky/sync/yannick/Documents/";
    download = "/home/nicky/sync/yannick/Downloads/";
    music = "/home/nicky/sync/yannick/Music/";
    pictures = "/home/nicky/sync/yannick/Pictures/";
    projects = "/home/nicky/sync/yannick/Projects/";
    publicShare = "/home/nicky/sync/yannick/Public/";
    templates = "/home/nicky/sync/yannick/Templates/";
    videos = "/home/nicky/sync/yannick/Videos/";
  };
}
