# home-manager wrapper for the BrowserOS neo package (see ./default.nix).
#
#   imports = [ ../../packages/browseros/home.nix ];
#   browseros.enable = true;
#
# BrowserOS neo is a separate, agent-driven browser that AI assistants connect
# to over MCP. It runs with the user's real logins in its own profile, while
# the main browser stays untouched.
{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.browseros;

  # The upstream agent skill is a single file (skills/browseros-neo/SKILL.md).
  # Fetch exactly that file at a pinned commit: the repo is a Chromium fork, so
  # pulling the tree would be gigabytes. `npx skills add browseros-ai/browseros
  # --skill browseros-neo` writes the same file; this makes it reproducible and
  # survive a `home-manager switch`. Bumping skillRev requires bumping the hash
  # (`nix-prefetch-url <raw url>`).
  skillFile = pkgs.fetchurl {
    url = "https://raw.githubusercontent.com/browseros-ai/browseros/${cfg.skillRev}/skills/browseros-neo/SKILL.md";
    sha256 = "0j1yg58ydana5p8zss7bmswb3rlq2l120rc6z662iv1rm8mpfqdn";
  };

  # Agent skill directories, mirroring packages/rea/home.nix and
  # packages/herdr/home.nix: `~/.agents/skills` is the shared dir OpenCode/Pi
  # read; Claude Code and Hermes Agent have their own.
  skillDirs = [
    ".agents"
    ".claude"
    ".hermes"
  ];

  skillLinks = listToAttrs (
    map (dir: nameValuePair "${dir}/skills/browseros-neo/SKILL.md" {
      source = skillFile;
      # The `skills` CLI may have written a real file here first; replace it so
      # the deployment stays declarative.
      force = true;
    }) skillDirs
  );
in

{
  options.browseros = {
    enable = mkEnableOption "BrowserOS neo (agent-driven browser for AI assistants)";

    package = mkOption {
      type = types.package;
      default = pkgs.browseros;
      defaultText = literalExpression "pkgs.browseros";
      description = "The BrowserOS neo package (packages/browseros/default.nix, via the ai-unstable overlay).";
    };

    installSkill = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Install the upstream agent skill (skills/browseros-neo/SKILL.md) into
        the agent skill directories and into OpenCode's config dir.
      '';
    };

    skillRev = mkOption {
      type = types.str;
      default = "512f9cc15962b00b65b2cb35c429ed3134764f84";
      defaultText = literalExpression ''"512f9cc15962b00b65b2cb35c429ed3134764f84"'';
      description = "Commit of browseros-ai/browseros the skill is taken from.";
    };

    autostart = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Start BrowserOS neo in the desktop session (an XDG autostart entry), so
        its MCP endpoint on 127.0.0.1 is already listening when an agent session
        starts.

        Why this is not cosmetic: MCP clients connect their configured servers
        once, when the session starts, and give a server that is unreachable at
        that moment no second chance. pi is the measured case: with the endpoint
        down at startup, `tool_search` returns nothing for that server on every
        later call in the same session - the failed connect is never retried,
        whether the server is `direct`, `deferred`, or `codemode` (measured
        2026-12-09 with a stub server that came up after startup: two successive
        `tool_search` calls, both empty). Recovery is a manual
        `/mcp reconnect browseros-neo` or `/reload`, so a browser that starts
        later - or that the user closes and reopens mid-day - silently costs
        every open session its neo tools.
      '';
    };
  };

  config = mkIf cfg.enable (mkMerge [
    {
      home.packages = [ cfg.package ];

      # BrowserOS ships its own desktop entry and icon in the package
      # (default.nix extraInstallCommands), so no extra MIME configuration is
      # needed here.
    }

    (mkIf cfg.autostart {
      # XDG autostart rather than a systemd user unit: this module also deploys
      # on standalone home-manager hosts (CachyOS laptop-p16), where
      # graphical-session.target integration cannot be assumed. NoDisplay keeps
      # it out of menus - the app has its own entry; this one exists only to
      # start the process so its MCP endpoint is listening before an agent
      # session connects (see the `autostart` option above for why that timing
      # is load-bearing).
      xdg.configFile."autostart/browseros-neo.desktop".text = ''
        [Desktop Entry]
        Type=Application
        Name=BrowserOS neo (MCP endpoint)
        Comment=Agent browser; must be running for pi/opencode to see its MCP tools
        Exec=${cfg.package}/bin/${cfg.package.meta.mainProgram}
        Terminal=false
        NoDisplay=true
        X-GNOME-Autostart-enabled=true
      '';
    })

    (mkIf cfg.installSkill {
      home.file = skillLinks;

      # OpenCode reads skills from its own config dir as well. BrowserOS's own
      # "Connect" writes a real file here (and a .browserclaw-managed.json next
      # to it); without `force` every switch after that aborts with "would be
      # clobbered". Same rule as the skillDirs above: the deployment wins.
      xdg.configFile."opencode/skills/browseros-neo/SKILL.md" = {
        source = skillFile;
        force = true;
      };
    })
  ]);
}
