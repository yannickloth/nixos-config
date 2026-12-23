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
  # Fallback budget before and after delegation. LiteLLM spends the budget on
  # the order tiers before the cross-rank cascade, so the walk is cumulative:
  # 11-l-lieutenant tier 1 (1) -> 10-l-second-lieutenant tier 0 (2), tier 1 (3), tier 2
  # (4) -> 08-l-warrant-officer tier 0 (5), tier 1 (6), tier 2 (7). A smaller cap
  # ends the walk inside 10-l-second-lieutenant and makes the documented cascade
  # unreachable. A build that carries the requested tier into the cascade skips
  # the target's delegated row and needs fewer hops; 7 covers both.
  fromCap = "2";
  toCap = "7";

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

  # The one `max_fallbacks:` line the splice rewrites. A format change that hid
  # it would leave the host on the pre-delegation cap with no error.
  maxFallbacksLines = text:
    builtins.filter (l: builtins.match "[[:space:]]*max_fallbacks:[[:space:]]*${fromCap}[[:space:]]*" l != null) (
      lines text
    );

  # Host component of a URL: scheme, userinfo, port and path removed. An IPv6
  # literal keeps its brackets, so `[::1]` stays comparable.
  urlHost = v:
    let
      scheme = builtins.split "://" v;
      # Authority only: cut at the first "/", so an "@" in the path cannot be
      # mistaken for userinfo. "://" split yields [before, sep, rest].
      afterScheme = if builtins.length scheme < 3 then "" else builtins.elemAt scheme 2;
      authority = builtins.head (builtins.split "/" afterScheme);
      atParts = builtins.split "@" authority;
      hostPart = builtins.elemAt atParts (builtins.length atParts - 1);
    in
    if builtins.match "\\[.*" hostPart != null
    then builtins.substring 0 (builtins.stringLength (builtins.head (builtins.split "]" hostPart)) + 1) hostPart
    else builtins.head (builtins.split "[:/]" hostPart);

  # True when `s` equals `p` or continues it with a dot: `localhost`,
  # `localhost.localdomain`, `laptop-p16`, `laptop-p16.example.ts.net`.
  prefixDot = s: p:
    s == p
    || (
      builtins.stringLength s > builtins.stringLength p
      && builtins.substring 0 (builtins.stringLength p) s == p
      && builtins.substring (builtins.stringLength p) 1 s == "."
    );

  # Loopback for the authority only: an unanchored match would also reject
  # Tailscale addresses such as 100.127.64.5 and ULA IPv6.
  hasLoopback = v:
    let
      h = urlHost v;
    in
    h == "::1" || h == "[::1]" || prefixDot h "localhost" || builtins.substring 0 4 h == "127.";

  # A host is present, and a bracketed IPv6 literal is closed.
  hasValidHost = v:
    let
      h = urlHost v;
    in
    builtins.stringLength h > 0
    && (builtins.substring 0 1 h != "[" || builtins.substring (builtins.stringLength h - 1) 1 h == "]");

  # True when the URL names this host, either bare or with a search domain.
  selfHost = v: host: prefixDot (urlHost v) host;

  # The base URL is handed to the OpenAI client, which appends
  # /chat/completions, so it must end in /v1. DNS host names are lower case,
  # and userinfo in the URL would hide the real authority. A line break would
  # splice arbitrary YAML into the generated config.
  validBaseURL = v:
    v == ""
    || (
      builtins.stringLength v >= 11
      && (builtins.substring 0 7 v == "http://" || builtins.substring 0 8 v == "https://")
      && builtins.substring (builtins.stringLength v - 3) 3 v == "/v1"
      && builtins.match ".*[A-Z@].*" v == null
      && builtins.length (builtins.split "\n" v) == 1
      && builtins.length (builtins.split "\r" v) == 1
      && hasValidHost v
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
    "  #"
    "  # max_fallbacks rises to ${toCap}: LiteLLM spends that budget on the order"
    "  # tiers before the cross-rank cascade, so the walk is cumulative."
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
  apply = { proxyConfig, delegateProxyBaseURL, hostName ? "" }:
    # Defence in depth: the option type already checks this, so a direct
    # caller of the helper cannot splice a malformed URL into the config.
    assert delegateProxyBaseURL == "" || validBaseURL delegateProxyBaseURL;
    assert delegateProxyBaseURL == ""
      || (parsesCompletely proxyConfig && builtins.length (maxFallbacksLines proxyConfig) == 1);
    # The self-host compare is case-sensitive, like DNS, and a trailing dot
    # would hide the host name.
    assert delegateProxyBaseURL == "" || hostName == "" || builtins.match ".*[A-Z].*" hostName == null;
    assert delegateProxyBaseURL == ""
      || hostName == ""
      || builtins.substring (builtins.stringLength hostName - 1) 1 hostName != ".";
    assert delegateProxyBaseURL == ""
      || hostName == ""
      || !(selfHost delegateProxyBaseURL hostName);
    if delegateProxyBaseURL == ""
    then proxyConfig
    else
      builtins.replaceStrings
        [
          "model_list:\n"
          "  max_fallbacks: ${fromCap}\n"
          "  # 11-l-lieutenant -> 10-l-second-lieutenant -> 08-l-warrant-officer is two hops.\n"
        ]
        [
          "model_list:\n\n${header}${concatMapStrings (deployment delegateProxyBaseURL) (modelNames proxyConfig)}"
          "  max_fallbacks: ${toCap}\n"
          "  # 11-l-lieutenant -> 10-l-second-lieutenant -> 08-l-warrant-officer: the budget below\n  # covers every order tier of each rank on the way.\n"
        ]
        proxyConfig;
}
