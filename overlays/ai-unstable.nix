# Overlay that swaps the fast-moving, AI-heavy tooling to unstable nixpkgs
# builds. The root flake applies it per-user to EVERY family account (the
# account list lives in users/ai-pkgs.nix: the adults and the kids — the kids
# learn to code with the same tooling on the NixOS hosts), while the
# standalone users/flake.nix (p16 on CachyOS) applies it to the adults only,
# where the kids stay on stable nixpkgs.
#
# Example: the opencode / jetbrains-toolbox / vscode you get on a stable
# channel lag unstable by weeks-to-months. These move fast because of built-in
# AI features, so they are pulled from nixos-unstable; netbeans is here for the
# same version-lead reason (an IDE, no AI angle). pi-coding-agent, hermes-agent,
# magpie, deepseek-harness, freehand, dial and rea are packaged in-tree
# (packages/pi, packages/hermes-agent, packages/magpie,
# packages/deepseek-harness, packages/freehand, packages/dial, packages/rea);
# pi's prebuilt bundle also avoids the source build and stands at 1.12.0 now
# (2026-12-29 bump; nixpkgs carried 1.10.0 at the 2026-12-13 pin).
{
  unstablePkgs,
  hermesAgent,
  browseros,
}:

_final: _prev: {
  # opencode v2 (2.0.29+, https://opencode.ai/v2): upstream publishes the CLI
  # as prebuilt per-platform npm tarballs under the new @opencode scope, so v2
  # is packaged in-tree (packages/opencode2) from the registry. nixpkgs-
  # unstable also builds the 2.x line from the monorepo source (2.5.0 at the
  # 2026-12-13 pin), but the in-tree pin is newer (2.7.0) and wraps one
  # self-contained Bun binary instead of building the monorepo: keep it while
  # it leads, and swap back to `unstablePkgs.opencode` (deleting
  # packages/opencode2) once nixpkgs catches up to the current release.
  # Upstream's desktop/GUI build is the same v2 release train, shipped only
  # as per-platform installers. nixpkgs-unstable also builds opencode-desktop
  # from the monorepo source (2.5.0 at the 2026-12-13 pin; it inherits
  # src/version/node_modules from its opencode), so the in-tree AppImage
  # wrap (2.7.0, packages/opencode-desktop) is kept only while its pin
  # leads — swap back to `unstablePkgs.opencode-desktop` (deleting
  # packages/opencode-desktop) once nixpkgs catches up.
  # History: v1.18.30/31 crashed on every prompt with a custom provider
  # ("TypeError: undefined is not an object (evaluating 'a.name')") — a circular
  # runtime import between packages/core/src/filesystem.ts and
  # filesystem/search.ts that the Bun 1.4 bundler evaluated in the wrong order,
  # leaving FileSystemSearch.node undefined; fixed upstream in PR #50439
  # (v1.18.32), so the in-tree patch of that era was dropped (see git history;
  # the packages/patches directory it lived in was removed back in 6d2d943).
  opencode = unstablePkgs.callPackage ../packages/opencode2 { };
  # opencode Desktop: the Electron GUI of the same v2 line, shipped upstream
  # only as per-platform installers, so it is wrapped in-tree
  # (packages/opencode-desktop) from the released AppImage, like
  # orca/browseros.
  # Self-contained: it bundles its own agent server, so it does not follow the
  # CLI pin above.
  opencode-desktop = unstablePkgs.callPackage ../packages/opencode-desktop { };
  # pi-coding-agent (pi.dev): packaged in-tree from upstream's per-platform
  # release bundle (packages/pi) at 1.12.0. nixpkgs carried 1.10.0 at the
  # 2026-12-13 pin (it was 1.7.0 at the 2026-12-01 pin while upstream was on
  # 1.8.0) but builds the monorepo from source; the prebuilt bundle avoids
  # that build and keeps the single-binary wrapper. pi's releases are what add
  # harness capability: MCP support landed as a built-in extension only in
  # 0.99.0 (pi CHANGELOG), which is why the stale npm-global 0.84.2 build on
  # this host could not see the BrowserOS neo server at all. Swap to
  # `unstablePkgs.pi-coding-agent` (deleting packages/pi) when the source
  # build is preferred.
  pi-coding-agent = unstablePkgs.callPackage ../packages/pi { };
  # herdr (herdr.dev, herdrdev/herdr): Rust terminal multiplexer / runtime that
  # keeps several coding agents (opencode, claude, codex, ...) in the tabs and
  # panes of one persistent session. Not in the stable channel at all (nixos-26.05
  # has no herdr), and the 0.9.x line moves fast, so it comes from unstable like
  # the rest of this list. The per-agent integrations (`herdr integration install
  # opencode`, ...) and the agent skill are handled by packages/herdr/home.nix.
  inherit (unstablePkgs) herdr;
  # Hermes Agent is packaged in-tree (packages/hermes-agent) from upstream's
  # uv.lock via uv2nix — it is not in nixpkgs at all.
  hermes-agent = hermesAgent;
  # magpie (yetone/magpie): menu-bar/TUI/CLI model switcher and the local
  # gateway every agent points at. Packaged in-tree (packages/magpie) and built
  # with unstable's Go, which go.mod requires (>= 1.26.8).
  magpie = unstablePkgs.callPackage ../packages/magpie { };
  # DeepSeek Harness (dsh): agent harness published only on npm, packaged
  # in-tree from the registry tarball (packages/deepseek-harness).
  deepseek-harness = unstablePkgs.callPackage ../packages/deepseek-harness { };
  # Freehand (microsoft/FreeHand): agent harness that leaves the decisions to
  # the model; published on PyPI as `freehand-ai`, the CLI command and import
  # are `freehand`. Built in-tree from the sdist (standard Python deps:
  # prompt_toolkit/rich/anthropic plus google-auth/requests for Vertex).
  freehand = unstablePkgs.callPackage ../packages/freehand { };
  # Dial (KiidxAtlas/dial, https://dial.rootatlas.dev): local-first, sandboxed
  # terminal coding agent harness. Not in nixpkgs at all, and upstream ships a
  # self-contained static Linux build, so it is wrapped in-tree
  # (packages/dial) from the release tarball. Installed by
  # users/{nicky,aeiuno}/*-hm.nix; presence here installs nothing by itself.
  dial = unstablePkgs.callPackage ../packages/dial { };
  # disabled — Open Code Review (ocr): Alibaba's AI code-review CLI. Not in
  # nixpkgs, and its npm wrapper downloads the Go binary at install time, so it
  # is built from the upstream source in-tree
  # (packages/open-code-review). The companion OpenCode plugin (ocr_review
  # tools + /ocr-review slash commands) and the node_modules its SDK imports
  # need are packaged next to it and deployed by users/opencode.nix. NOTE:
  # open-codereview.ai serves no LLM API — `ocr` consumes the providers already
  # configured in opencode, so this is a package + plugin, not a provider
  # entry.
  # open-code-review = unstablePkgs.callPackage ../packages/open-code-review { };
  # open-code-ocr-plugin = unstablePkgs.callPackage ../packages/open-code-review/plugin-deps.nix { };
  # REA (rea-agents): MCP+CLI reverse-engineering toolkit, published only on
  # npm, packaged in-tree from the registry tarball (packages/rea).
  rea = unstablePkgs.callPackage ../packages/rea { };
  # OpenSpec (openspec.dev, Fission-AI/OpenSpec): spec-driven workflow CLI that
  # generates the openspec-* skills and opsx-* commands an agent invokes. It is
  # in nixpkgs, but the stable channel (nixos-26.05) still carries 1.4.1 while
  # upstream releases quickly (2.3.0 in unstable at the 2026-12-13 pin), so it
  # follows the rest of the AI tooling from unstable. Installed by
  # users/opencode.nix next to the ocr CLI; the per-project skills and commands
  # come from `openspec init --tools opencode`.
  inherit (unstablePkgs) openspec;
  # Orca (ADE): not in nixpkgs and only shipped as a prebuilt Electron AppImage,
  # wrapped as a normal derivation in packages/orca. Exposed here so the adults
  # (nicky, aeiuno) get `pkgs.orca` on every host.
  orca = unstablePkgs.callPackage ../packages/orca { };
  # BrowserOS neo: agent-driven browser that AI assistants drive over MCP with
  # the user's real logins. Packaged in-tree from the upstream AppImage.
  inherit browseros;
  # JetBrains Toolbox: since nixpkgs 1d27ee7ba186 (the "update download
  # URLs to non-CDN links" fix) and the 2026-12-13 nixos-unstable
  # (3.10.0.90010) the in-tree override with the re-pointed source and rebuilt
  # FHS env is no longer needed — the override existed only to bump past the
  # stale tarball host and the stale version. Upstream's package.nix itself
  # runs the binary with --update-failed and carries the same src tarball.
  inherit (unstablePkgs) jetbrains-toolbox;
  # NetBeans (apache/netbeans): the IDE stable lags (30 at the 26.05 pin)
  # while unstable carries the current release (32 at the 2026-12-13 pin)
  # — the same version-lead reason jetbrains-toolbox is here. Installed
  # for nicky only (users/nicky/nicky-hm.nix); presence in this overlay
  # installs nothing by itself.
  inherit (unstablePkgs) netbeans;
  inherit (unstablePkgs) vscode;
}
