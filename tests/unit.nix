# nix-unit tests for the pure helpers in lib/default.nix.
# Run with: nix-unit tests/unit.nix   (or `nix flake check`)
let
  helpers = import ../lib;
  delegation = import ../lib/litellm-delegation.nix;
  # Minimal stand-ins for the NixOS `users.users` attrset.
  users = {
    alice = { uid = 1000; home = "/home/alice"; };
    bob = { uid = 1001; home = "/var/home/bob"; };
    carol = { uid = null; home = "/home/carol"; };
  };
in
{
  testParseAppRefId = {
    expr = helpers.parseAppRef "app/org.kde.krita/x86_64/stable";
    expected = "org.kde.krita";
  };

  testParseAppRefNestedNamespace = {
    expr = helpers.parseAppRef "runtime/org.freedesktop.Platform/x86_64/24.08";
    expected = "org.freedesktop.Platform";
  };

  testFilterExistingUsers = {
    expr = helpers.filterExistingUsers users [ "alice" "nobody" "bob" ];
    expected = [ "alice" "bob" ];
  };

  testMissingUsers = {
    expr = helpers.missingUsers users [ "alice" "nobody" ];
    expected = [ "nobody" ];
  };

  testMissingUsersOrUid = {
    # carol exists but has no explicit uid; the Tor block needs numeric uids.
    expr = helpers.missingUsersOrUid users [ "alice" "carol" "nobody" ];
    expected = [ "carol" "nobody" ];
  };

  testFilterExistingFolders = {
    expr = helpers.filterExistingFolders { "A" = { }; "B" = { }; } [ "A" "C" ];
    expected = [ "A" ];
  };

  testAclStampOrderIndependent = {
    expr = helpers.aclStamp [ "b" "a" ] [ "sven" ] == helpers.aclStamp [ "a" "b" ] [ "sven" ];
    expected = true;
  };

  testAclStampChangesWithFolders = {
    expr = helpers.aclStamp [ "a" ] [ "sven" ] == helpers.aclStamp [ "a" "b" ] [ "sven" ];
    expected = false;
  };

  testHomePathCustom = {
    expr = helpers.homePathFor users "bob";
    expected = "/var/home/bob";
  };

  testHomePathFallback = {
    expr = helpers.homePathFor users "nobody";
    expected = "/home/nobody";
  };

  testOptArgNull = {
    expr = helpers.optArg null;
    expected = "none";
  };

  testOptArgNumber = {
    expr = helpers.optArg 12;
    expected = "12";
  };

  testJsonArgFloatRendering = {
    expr = helpers.jsonArg 0.35;
    expected = "0.35";
  };

  testJsonArgNull = {
    expr = helpers.jsonArg null;
    expected = "none";
  };

  testJsonFileIndented = {
    expr = helpers.jsonFile { a = 1; b = [ "x" ]; };
    expected = "{\n  \"a\": 1,\n  \"b\": [\n    \"x\"\n  ]\n}\n";
  };

  testJsonFileEmptyContainers = {
    expr = helpers.jsonFile { a = { }; b = [ ]; };
    expected = "{\n  \"a\": { },\n  \"b\": [ ]\n}\n";
  };

  testJsonFileScalarRendering = {
    # Floats, null, bools and escapes render exactly as builtins.toJSON does.
    expr =
      let
        value = {
          f = 0.35;
          n = null;
          b = true;
          s = "a\nb\"c\\d";
        };
      in builtins.toJSON (builtins.fromJSON (helpers.jsonFile value)) == builtins.toJSON value;
    expected = true;
  };

  testJsonFileMatchesCompactDocument = {
    # The indented text describes the same document as the one-line text.
    expr =
      let
        value = {
          model = "proxy/11-l-lieutenant";
          providers = {
            proxy = {
              npm = "ai";
              options = {
                baseURL = "http://127.0.0.1:4000/v1";
                ranks = [
                  "11-l-lieutenant"
                  {
                    name = "04-l-sergeant";
                    cost = 0.25;
                  }
                ];
              };
            };
          };
        };
      in builtins.toJSON (builtins.fromJSON (helpers.jsonFile value)) == builtins.toJSON value;
    expected = true;
  };

  testJsonFileDerivationIsOutPath = {
    # builtins.toJSON renders a derivation as its outPath; the indented text
    # must not expand the derivation into its attributes.
    expr =
      let
        value = {
          tool = derivation {
            name = "fake";
            system = "x86_64-linux";
            builder = "/bin/sh";
            args = [ "-c" "true" ];
          };
        };
      in
      builtins.length
        (builtins.filter (l: builtins.match ".*drvPath.*" l != null)
          (builtins.filter builtins.isString (builtins.split "\n" (helpers.jsonFile value))))
      == 0;
    expected = true;
  };

  testParseAppRefMalformed = {
    expr = helpers.parseAppRef "not-an-app-ref";
    expectedError.type = "ThrownError";
    expectedError.msg = "malformed app ref";
  };

  testPrivateNetRulesTcpOnly = {
    expr = builtins.length (builtins.filter builtins.isString (builtins.split "\n" (helpers.privateNetRules { tcp = [ "22" ]; })));
    expected = 2;
  };

  testPrivateNetRulesEmpty = {
    expr = helpers.privateNetRules { };
    expected = "";
  };

  testPrivateNetRulesProtocols = {
    expr = builtins.match ".*ip saddr.*tcp dport.*ip6 saddr.*tcp dport.*udp dport.*" (
      helpers.privateNetRules { tcp = [ "1" ]; udp = [ "2" ]; }
    ) != null;
    expected = true;
  };

  # v6 = false drops the IPv6 half (used by rules whose traffic is IPv4-only,
  # where fe80::/10 would match every host on the link).
  testPrivateNetRulesV6Off = {
    expr = builtins.length (
      builtins.filter builtins.isString (
        builtins.split "\n" (
          helpers.privateNetRules {
            tcp = [ "1" ];
            udp = [ "2" ];
            v6 = false;
          }
        )
      )
    );
    expected = 2;
  };

  testPrivateNetRulesV6OffNoIp6 = {
    expr =
      builtins.match ".*ip6.*" (
        helpers.privateNetRules {
          tcp = [ "1" ];
          v6 = false;
        }
      ) == null;
    expected = true;
  };

  testPrivateNetRulesCounter = {
    expr =
      builtins.match ".*dport [{] 1 [}] counter accept.*" (
        helpers.privateNetRules {
          tcp = [ "1" ];
          counter = true;
        }
      ) != null;
    expected = true;
  };

  # The discovery-answer rule: sport match, ephemeral dport bound, IPv4 only.
  testPrivateNetSportRulesShape = {
    expr = helpers.privateNetSportRules {
      udp = [ "35891" ];
      dport = [ "32768-60999" ];
      v4 = "192.168.178.0/24";
    };
    expected = "ip saddr { 192.168.178.0/24 } udp sport { 35891 } udp dport { 32768-60999 } accept";
  };

  testPrivateNetSportRulesNoIp6 = {
    expr =
      builtins.match ".*ip6.*" (
        helpers.privateNetSportRules {
          udp = [ "1" ];
          dport = [ "1024-65535" ];
        }
      ) == null;
    expected = true;
  };

  # An unbounded sport rule is the shape the game module must NOT emit: it
  # accepts every UDP port from its source range. Pinned here so a future
  # edit that drops `dport` shows up as a failing test.
  testPrivateNetSportRulesUnboundedHasNoDport = {
    expr = builtins.match ".*udp dport.*" (helpers.privateNetSportRules { udp = [ "1" ]; }) == null;
    expected = true;
  };

  testPrivateNetSportRulesEmpty = {
    expr = helpers.privateNetSportRules { udp = [ ]; };
    expected = "";
  };

  testPrivateNetSportRulesCounter = {
    expr =
      builtins.match ".*sport [{] 1 [}] udp dport [{] 2 [}] counter accept.*" (
        helpers.privateNetSportRules {
          udp = [ "1" ];
          dport = [ "2" ];
          counter = true;
        }
      ) != null;
    expected = true;
  };

  testTorBlockRules = {
    expr = builtins.match ".*meta skuid.*1000, 1001.*127.0.0.0/8.*::1.*9050, 9051, 9150.*" (
      helpers.torBlockRules { uids = [ 1000 1001 ]; socksPort = 9050; controlPort = 9051; browserPort = 9150; }
    ) != null;
    expected = true;
  };

  testSelectFoldersForHost = {
    expr = builtins.attrNames (helpers.selectFoldersForHost {
      A = { devices = [ "xps" "hera" ]; };
      B = { devices = [ "hera" ]; };
    } "xps");
    expected = [ "A" ];
  };

  # laptop-hera's /data is a 1 TB disk that already carries ~700 GB of synced
  # data; the music library alone is ~230 GB and filled it once. The pool keeps
  # hera out of that folder (services/syncthing/pool.nix) — a one-word edit
  # there would silently start copying the library onto hera again, so pin it.
  testHeraDoesNotSyncMusic = {
    expr =
      (helpers.selectFoldersForHost (import ../services/syncthing/pool.nix).folders "laptop-hera")
      ? "music";
    expected = false;
  };

  testReadmeTargets = {
    expr = helpers.readmeTargets { bob = { home = "/var/home/bob"; }; } { bob = /dev/null; };
    expected = [ { user = "bob"; target = "/var/home/bob/README.md"; } ];
  };

  testAppIdsOf = {
    expr = helpers.appIdsOf [ "app/org.kde.krita/x86_64/stable" "app/org.gnome.Cheese/x86_64/stable" ];
    expected = [ "org.kde.krita" "org.gnome.Cheese" ];
  };

  testSshKeyInstallScript = {
    expr = builtins.match ".*install -m 0600 -o alice -g users.*agenix_alice.*" (
      helpers.sshKeyInstallScript {
        installBin = "install";
        keys = [ { user = "alice"; home = "/home/alice"; secret = "/run/agenix/ssh-user-alice"; } ];
      }
    ) != null;
    expected = true;
  };

  # LiteLLM proxy delegation (lib/litellm-delegation.nix).
  testDelegationDisabled = {
    expr = delegation.apply {
      proxyConfig = "model_list:\n  - model_name: \"a\"\n";
      delegateProxyBaseURL = "";
    };
    expected = "model_list:\n  - model_name: \"a\"\n";
  };

  testDelegationPerModel = {
    expr =
      let
        out = delegation.apply {
          proxyConfig = "model_list:\n  - model_name: \"a\"\n  - model_name: \"b\"\n  max_fallbacks: ${delegation.fromCap}\n";
          delegateProxyBaseURL = "http://server-nike:4000/v1";
        };
        count = sep: s: builtins.length (builtins.filter builtins.isString (builtins.split sep s)) - 1;
      in
      [
        (count "order: 0" out)
        (count "max_fallbacks: ${delegation.toCap}" out)
        (count "api_base: http://server-nike:4000/v1" out)
      ];
    expected = [
      2
      1
      2
    ];
  };

  # The requirement the delegating host must keep: by default it delegates EVERY model to the primary,
  # and answers locally only when the primary fails. Structural shape of that promise:
  #   * one order-0 row per model name, all pointing at the primary proxy;
  #   * no local row is promoted to order 0, and no local order changes;
  #   * the delegated row fails fast (num_retries 0) so a dead primary costs one attempt, then local;
  #   * every delegated row precedes the local rows in the document (so a reader sees the default first).
  testDelegationIsDefaultFirst = {
    expr =
      let
        out = delegation.apply {
          proxyConfig = "model_list:\n  - model_name: \"a\"\n    litellm_params:\n      order: 1\n  - model_name: \"b\"\n    litellm_params:\n      order: 1\n  - model_name: \"a\"\n    litellm_params:\n      order: 2\n  max_fallbacks: ${delegation.fromCap}\n";
          delegateProxyBaseURL = "http://server-nike:4000/v1";
        };
        count = sep: builtins.length (builtins.filter builtins.isString (builtins.split sep out)) - 1;
        beforeFirstLocal = builtins.head (builtins.split "order: 1" out);
      in
      [
        (count "  - model_name: ")
        (count "order: 0")
        (count "api_base: http://server-nike:4000/v1")
        (count "num_retries: 0")
        (count "order: 1")
        (count "order: 2")
        (builtins.match ".*PRIMARY-PROXY DELEGATION.*" beforeFirstLocal != null)
      ];
    expected = [
      5
      2
      2
      2
      2
      1
      true
    ];
  };

  # The cap explanation must land on both module paths.
  testDelegationHeaderLands = {
    expr =
      let
        out = delegation.apply {
          proxyConfig = "model_list:\n  - model_name: \"a\"\n  max_fallbacks: ${delegation.fromCap}\n";
          delegateProxyBaseURL = "http://server-nike:4000/v1";
        };
      in
      builtins.length (builtins.filter (l: builtins.match ".*rises to ${delegation.toCap}.*" l != null) (delegation.lines out));
    expected = 1;
  };

  # An unquoted model name would silently lose its rank; the guard must throw.
  testDelegationGuard = {
    expr = !(builtins.tryEval (delegation.apply {
      proxyConfig = "model_list:\n  - model_name: a\n  max_fallbacks: ${delegation.fromCap}\n";
      delegateProxyBaseURL = "http://server-nike:4000/v1";
    })).success;
    expected = true;
  };

  testDelegationBaseURL = {
    expr = map delegation.validBaseURL [
      "http://server-nike:4000/v1"
      "https://server-nike:4000/v1"
      "http://100.127.64.5:4000/v1"
      "http://127.0.0.1:4000/v1"
      "http://127.1.2.3:4000/v1"
      "http://[::1]:4000/v1"
      "http://localhost.localdomain:4000/v1"
      "http://LOCALHOST:4000/v1"
      "http://user:pass@server-nike:4000/v1"
      "http://server-nike:4000"
      "http://:4000/v1"
      "http://[::1/v1"
      "http://server-nike:4000/v1\nx: y"
      ""
    ];
    expected = [
      true
      true
      true
      false
      false
      false
      false
      false
      false
      false
      false
      false
      false
      true
    ];
  };

  # The cap guard must fire when the literal carries another value.
  testDelegationCapGuard = {
    expr = !(builtins.tryEval (delegation.apply {
      proxyConfig = "model_list:\n  - model_name: \"a\"\n  max_fallbacks: 3\n";
      delegateProxyBaseURL = "http://server-nike:4000/v1";
    })).success;
    expected = true;
  };

  # Delegating to this host would recurse through the same model group.
  testDelegationSelfHost = {
    expr = !(builtins.tryEval (delegation.apply {
      proxyConfig = "model_list:\n  - model_name: \"a\"\n  max_fallbacks: ${delegation.fromCap}\n";
      delegateProxyBaseURL = "http://laptop-p16:4000/v1";
      hostName = "laptop-p16";
    })).success;
    expected = true;
  };

  testDelegationSelfHostFqdn = {
    expr = !(builtins.tryEval (delegation.apply {
      proxyConfig = "model_list:\n  - model_name: \"a\"\n  max_fallbacks: ${delegation.fromCap}\n";
      delegateProxyBaseURL = "http://laptop-p16.bee-blues.ts.net:4000/v1";
      hostName = "laptop-p16";
    })).success;
    expected = true;
  };

  testDelegationRejectsBadURL = {
    expr = !(builtins.tryEval (delegation.apply {
      proxyConfig = "model_list:\n  - model_name: \"a\"\n  max_fallbacks: ${delegation.fromCap}\n";
      delegateProxyBaseURL = "http://evil.example:9/v1\n  - model_name: \"evil\"";
    })).success;
    expected = true;
  };

  testDelegationRejectsTrailingDotHostname = {
    expr = !(builtins.tryEval (delegation.apply {
      proxyConfig = "model_list:\n  - model_name: \"a\"\n  max_fallbacks: ${delegation.fromCap}\n";
      delegateProxyBaseURL = "http://laptop-p16:4000/v1";
      hostName = "laptop-p16.";
    })).success;
    expected = true;
  };
}
