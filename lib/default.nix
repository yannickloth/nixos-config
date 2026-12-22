# Pure helper functions extracted from the modules so they can be unit-tested
# with nix-unit (tests/unit.nix) and snapshotted with namaka
# (tests/snapshots.nix) without evaluating a full system.
#
# Keep this file dependency-free (builtins only): it must stay importable from
# modules, packages and the test derivations alike.
rec {
  # "app/org.kde.krita/x86_64/stable" -> "org.kde.krita"
  # A malformed ref fails with a readable message instead of an opaque elemAt
  # error (this used to break the whole host evaluation).
  parseAppRef =
    ref:
    let
      parts = builtins.filter builtins.isString (builtins.split "/" ref);
    in
    if builtins.length parts >= 2 then
      builtins.elemAt parts 1
    else
      throw "apps.flatpak: malformed app ref '${ref}' (expected app/<id>/<arch>/<branch>)";

  # Replace the 32-character store hash in every /nix/store path with a fixed
  # token, keeping the package name and version that follows it.
  #
  # The hash is a content fingerprint: it changes whenever the file content
  # changes (a README edit) or the package is rebuilt (a flake update). The
  # snapshots of generated unit scripts compare *script logic*, so those hashes
  # are noise there, and leaving them in made the snapshots check fail on every
  # README edit. The name and version stay visible, so a snapshot still records
  # which package the script calls.
  scrubStorePaths =
    str:
    builtins.concatStringsSep "" (
      builtins.map
        (part: if builtins.isList part then "/nix/store/<hash>-" else part)
        (builtins.split "(/nix/store/[0-9a-z]{32}-)" str)
    );

  # curl retry policy for sandboxed source downloads (fetchurl).
  #
  # GitHub answers archive/codeload requests from GitHub Actions runners with
  # HTTP 429 (Too Many Requests): runner IPs are shared, and a build sandbox
  # sends unauthenticated requests, which get the lowest quota. nixpkgs fetchurl
  # defaults to "--retry 3" with 1s/2s/4s backoff, so it gives up within 7
  # seconds - inside the 429 window - and the evaluation fails.
  #
  # Set it here, in the derivation, not in CI: fetchurl reads NIX_CURL_FLAGS
  # from the nix daemon's environment, which a workflow step cannot change.
  # curlOpts is baked into the derivation, so it applies wherever the
  # derivation is built. It does not change the fixed output path, so caches
  # stay valid.
  fetchRetryOpts = "--retry 10 --retry-delay 15 --retry-max-time 300";

  # Users in `candidates` that actually exist in the `users` attrset.
  filterExistingUsers = users: candidates: builtins.filter (u: builtins.hasAttr u users) candidates;

  # Users in `candidates` that do NOT exist in the `users` attrset.
  missingUsers = users: candidates: builtins.filter (u: !(builtins.hasAttr u users)) candidates;

  # Users missing, or present without an explicit uid (auto-allocated uids are
  # null at build time, which breaks rules that key on them).
  missingUsersOrUid =
    users: candidates:
    builtins.filter (u: !(builtins.hasAttr u users) || users.${u}.uid == null) candidates;

  # Subset of `candidates` that are declared folders in `folders`.
  filterExistingFolders = folders: candidates: builtins.filter (f: builtins.hasAttr f folders) candidates;

  # Stable stamp for the expensive recursive ACL repair: same folder/kid sets
  # (in any order) produce the same hash.
  aclStamp =
    folders: kids:
    builtins.hashString "sha256" (builtins.concatStringsSep ":" (builtins.sort builtins.lessThan (folders ++ kids)));

  # Home directory for a user, falling back to /home/<name> when the account is
  # not declared on this host.
  homePathFor =
    users: name:
    let
      user = users.${name} or null;
    in
    if user == null || user.home == null then "/home/${name}" else user.home;

  # Scalar formatting for the strata config patcher: null means "not set" and
  # is passed as the literal "none" (the patcher's sentinel).
  optArg = v: if v == null then "none" else toString v;
  jsonArg = v: if v == null then "none" else builtins.toJSON v;

  # JSON text for a generated config file, with two spaces of indentation per
  # nesting level. jsonArg above stays on one line on purpose: it is a command
  # argument. This one is for files the user opens in an editor.
  #
  # builtins.toJSON writes the whole document on one line. That is fine for a
  # parser and unreadable in ~/.config/opencode/opencode.json: every switch
  # leaves one very long line there, and a diff of that file is one line too.
  #
  # This helper adds whitespace only. Keys, strings, numbers, booleans, null,
  # escapes and derivation rendering all go through builtins.toJSON, so the two
  # renderings describe the same document (the unit tests in tests/unit.nix
  # assert that by parsing the indented text back). Key order is
  # builtins.attrNames, the order builtins.toJSON uses. The text ends with a
  # newline, so the installed file is a plain text file: editors and `diff`
  # treat the last line as a line.
  jsonFile =
    let
      indent = 2;
      spaces = n: builtins.concatStringsSep "" (builtins.genList (_: " ") n);
      render =
        level: v:
        let
          t = builtins.typeOf v;
        in
        if v == null then
          "null"
        else if t == "list" then
          if v == [ ] then "[ ]"
          else
            "[\n"
            + builtins.concatStringsSep ",\n"
              (map (x: spaces (level + indent) + render (level + indent) x) v)
            + "\n" + spaces level + "]"
        # builtins.toJSON renders a derivation as its outPath. Walking the
        # attrset would instead spell out all of its attributes.
        else if t == "set" && v ? outPath && v ? drvPath then
          builtins.toJSON v
        else if t == "set" then
          if v == { } then "{ }"
          else
            "{\n"
            + builtins.concatStringsSep ",\n"
              (map
                (k: spaces (level + indent) + builtins.toJSON k + ": " + render (level + indent) v.${k})
                (builtins.attrNames v)
              )
            + "\n" + spaces level + "}"
        else
          builtins.toJSON v;
    in
    value: render 0 value + "\n";


  # Private source ranges used by the scoped service rules (LAN + CGNAT +
  # link-local for IPv4; ULA + link-local for IPv6).
  privateV4 = "192.168.0.0/16, 10.0.0.0/8, 172.16.0.0/12, 100.64.0.0/10";
  privateV4LinkLocal = "${privateV4}, 169.254.0.0/16";
  privateV6 = "fe80::/10, fc00::/7";

  # nftables accept rules for one service's ports from private ranges only
  # (avahi/steam/sonos). A protocol with an empty port list emits nothing.
  privateNetRules =
    {
      tcp ? [ ],
      udp ? [ ],
      v4 ? privateV4,
    }:
    let
      mk = family: proto: saddr: ports: "${family} saddr { ${saddr} } ${proto} dport { ${builtins.concatStringsSep ", " ports} } accept";
      perProto = proto: ports: [
        (mk "ip" proto v4 ports)
        (mk "ip6" proto privateV6 ports)
      ];
    in
    builtins.concatStringsSep "\n" (
      (if tcp == [ ] then [ ] else perProto "tcp" tcp)
      ++ (if udp == [ ] then [ ] else perProto "udp" udp)
    );

  # nftables accept rules for the REPLY side of a LAN discovery probe. A client
  # broadcasts to a fixed port; the server answers unicast FROM that port to an
  # ephemeral client port, so the reply matches on `udp sport`, not on dport,
  # and conntrack does not mark it `established` - the probe's destination was
  # the broadcast address, so the reply is not the reverse tuple. Used by the
  # OpenRA "Local Network" list: BeaconLib binds UDP 35891 (Beacon.cs
  # `DiscoveryPort = 35891`, `Bind(new IPEndPoint(IPAddress.Any, DiscoveryPort))`).
  privateNetSportRules =
    {
      udp,
      v4 ? privateV4,
    }:
    let
      mk =
        family: saddr: ports:
        "${family} saddr { ${saddr} } udp sport { ${builtins.concatStringsSep ", " ports} } accept";
    in
    builtins.concatStringsSep "\n" (
      if udp == [ ] then
        [ ]
      else
        [
          (mk "ip" v4 udp)
          (mk "ip6" privateV6 udp)
        ]
    );

  # Tor: block the kids' uids from the local SOCKS/control/Tor-Browser ports.
  torBlockRules =
    {
      uids,
      socksPort,
      controlPort,
      browserPort,
    }:
    let
      uidSet = builtins.concatStringsSep ", " (builtins.map toString uids);
      ports = "${toString socksPort}, ${toString controlPort}, ${toString browserPort}";
    in
    ''
      chain tor-block-kids {
        type filter hook output priority 0; policy accept;
        meta skuid { ${uidSet} } ip daddr 127.0.0.0/8 tcp dport { ${ports} } reject with tcp reset
        meta skuid { ${uidSet} } ip6 daddr ::1 tcp dport { ${ports} } reject with tcp reset
      }
    '';

  # Syncthing: the subset of declared folders that list this host as a peer.
  selectFoldersForHost =
    folders: self:
    builtins.listToAttrs (
      builtins.filter (x: x != null) (
        builtins.map (
          name:
          if builtins.elem self (folders.${name}.devices or [ ]) then
            {
              inherit name;
              value = folders.${name};
            }
          else
            null
        ) (builtins.attrNames folders)
      )
    );

  # Per-user README targets (home directory + file name).
  readmeTargets =
    users: files:
    builtins.map (user: {
      inherit user;
      target = "${homePathFor users user}/README.md";
    }) (builtins.attrNames files);

  # Flatpak: app ids of a list of refs (used to match cfg.overrides).
  appIdsOf = refs: builtins.map parseAppRef refs;

  # Shell snippet installing the family SSH identities (used by
  # services/ssh-user-keys.nix and snapshotted by the tests).
  sshKeyInstallScript =
    {
      installBin,
      keys,
    }:
    builtins.concatStringsSep "\n" (
      builtins.map (k: ''
        if [ -r "${k.secret}" ]; then
          ${installBin} -d -m 0700 -o ${k.user} -g users "${k.home}/.ssh"
          ${installBin} -m 0600 -o ${k.user} -g users "${k.secret}" "${k.home}/.ssh/agenix_${k.user}"
        else
          echo "ssh-user-keys: ${k.secret} missing; skipping ${k.user}" >&2
        fi
      '') keys
    );
}
