# Pure helpers for the LiteLLM proxy "primary-proxy delegation".
#
# Shared by services/litellm-proxy.nix (NixOS) and
# packages/litellm-proxy/home.nix (home-manager), so the two modules cannot
# drift. builtins only, like default.nix, so it stays importable from modules,
# packages and the test derivations alike.
#
# The feature: a non-primary instance (laptop-p16) forwards every model to the
# primary (server-nike) with one extra `order: 0` deployment per model name.
# The local deployments that follow are unchanged and answer only when the
# primary is unreachable. Delegated rows carry zero cost: the primary prices
# the request, so counting the passed-through usage again would double the
# spend.
rec {
  # Lines of a multiline string (builtins.split interleaves its separators, so
  # keep the strings only).
  lines = text: builtins.filter builtins.isString (builtins.split "\n" text);

  unique = xs: builtins.foldl' (acc: x: if builtins.elem x acc then acc else acc ++ [ x ]) [ ] xs;

  concatMapStrings = f: xs: builtins.concatStringsSep "" (map f xs);

  # Every `- model_name: "NAME"` line, strictly parsed.
  strictNames = text:
    builtins.filter (m: m != null) (
      map (line: builtins.match "[[:space:]]*- model_name: \"(.*)\"" line) (lines text)
    );

  # Every line that starts a model entry, however it is spelled.
  looseNameLines = text:
    builtins.filter (l: builtins.match "[[:space:]]*- model_name:.*" l != null) (lines text);

  modelNames = text: unique (map builtins.head (strictNames text));

  # True when the strict parse covers every model line and finds at least one.
  # A line that fails it would lose its rank from the delegation with no error.
  parsesCompletely = text:
    builtins.length (strictNames text) == builtins.length (looseNameLines text)
    && modelNames text != [ ];

  # The one `max_fallbacks: 2` line the splice rewrites. A format change that
  # hid it would leave the host on the pre-delegation cap with no error.
  maxFallbacksLines = text:
    builtins.filter (l: builtins.match "[[:space:]]*max_fallbacks:[[:space:]]*2[[:space:]]*" l != null) (
      lines text
    );

  # The base URL is handed to the OpenAI client, which appends
  # /chat/completions, so it must end in /v1. A loopback or own-host target
  # would make the proxy call its own model group again.
  hasLoopback = s:
    builtins.length (builtins.split "127[.]" s) > 1
    || builtins.length (builtins.split "::1" s) > 1
    || builtins.length (builtins.split "localhost" s) > 1;

  # Host component of a URL, without scheme, port or path: exact, so a host
  # name from the module can be compared without regex escaping.
  urlHost = v:
    let
      scheme = builtins.split "://" v;
    in
    if builtins.length scheme < 3 then "" else builtins.head (builtins.split "[:/]" (builtins.elemAt scheme 2));

  validBaseURL = v:
    v == ""
    || (
      builtins.stringLength v >= 11
      && (builtins.substring 0 7 v == "http://" || builtins.substring 0 8 v == "https://")
      && builtins.substring (builtins.stringLength v - 3) 3 v == "/v1"
      && !(hasLoopback v)
    );

  # `model_info.id` keys cooldown, health and usage state and appears in
  # query strings; keep it free of path separators.
  sanitizeId = name: builtins.replaceStrings [ "/" ] [ "-" ] name;

  header = builtins.concatStringsSep "\n" [
    "  # ---------------------------------------------------------------------------"
    "  # PRIMARY-PROXY DELEGATION (order 0)"
    "  #"
    "  # delegateProxyBaseURL is set on this host, so every model is forwarded to"
    "  # the primary proxy first. The primary does the real routing and logs the"
    "  # request; the local deployments below are untouched and answer only when"
    "  # the primary is unreachable, with their unchanged order and failover."
    "  # Delegated rows are pinned to zero cost: the primary prices the request,"
    "  # so counting the passed-through usage here again would double the spend."
    "  # ---------------------------------------------------------------------------"
    ""
  ];

  deployment = baseURL: name: builtins.concatStringsSep "\n" [
    "  - model_name: \"${name}\""
    "    litellm_params:"
    "      model: openai/${name}"
    "      api_base: ${baseURL}"
    "      api_key: os.environ/LITELLM_MASTER_KEY"
    "      order: 0"
    "      # Budgets exceed the primary's own (600/180), so a legitimate lazy"
    "      # Strata load there is never cut off here. num_retries 0 keeps an"
    "      # outage short: one attempt, then the local rows."
    "      timeout: 900"
    "      stream_timeout: 300"
    "      num_retries: 0"
    "    model_info:"
    "      id: delegate-${sanitizeId name}"
    "      input_cost_per_token: 0"
    "      output_cost_per_token: 0"
    ""
  ];

  # The config the proxy actually runs: the input unchanged on the primary
  # (empty base URL), otherwise with the delegation deployments prepended.
  #
  # max_fallbacks rises from 2 to 7. LiteLLM spends the fallback budget on the
  # order tiers before the cross-rank cascade, so the walk is cumulative:
  # lieutenant tier 1 (1) -> second-lieutenant tier 0 (2), tier 1 (3), tier 2
  # (4) -> warrant-officer tier 0 (5), tier 1 (6), tier 2 (7). A smaller cap
  # ends the walk inside second-lieutenant and makes the documented cascade
  # unreachable.
  apply = { proxyConfig, delegateProxyBaseURL, hostName ? "" }:
    assert delegateProxyBaseURL == ""
      || (parsesCompletely proxyConfig && builtins.length (maxFallbacksLines proxyConfig) == 1);
    assert delegateProxyBaseURL == ""
      || hostName == ""
      || urlHost delegateProxyBaseURL != hostName;
    if delegateProxyBaseURL == ""
    then proxyConfig
    else
      builtins.replaceStrings
        [
          "model_list:\n"
          "  max_fallbacks: 2\n"
          "  # lieutenant -> second-lieutenant -> warrant-officer is two hops.\n"
        ]
        [
          "model_list:\n\n${header}${concatMapStrings (deployment delegateProxyBaseURL) (modelNames proxyConfig)}"
          "  max_fallbacks: 7\n"
          "  # lieutenant -> second-lieutenant -> warrant-officer: the budget below\n  # covers every order tier of each rank on the way.\n"
        ]
        proxyConfig;
}
