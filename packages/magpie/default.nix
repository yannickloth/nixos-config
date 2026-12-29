# magpie (yetone/magpie) — "every agent's model, one place": a TUI/CLI tool
# (and optional menu-bar app) that points Codex/Claude Code/opencode/... at
# one local gateway (127.0.0.1:3425) and one model catalog.
#
# Not in nixpkgs, so it is packaged in-tree from the upstream source.
#
# This build is the terminal-only (`nogui`) variant. The GUI build links GTK 3
# + WebKitGTK 4.1 through cgo, but on this repo's target machines (Plasma +
# NVIDIA/CachyOS, WebKitGTK 2.52.6) the webview aborts or renders a blank white
# window regardless of backend/sandbox/DMA-BUF settings. The CLI/TUI provides
# the same gateway and model-switching functionality, so we use that.
#
# Building it here also means magpie's self-updater is bypassed: update by
# bumping `version`/`src` and rebuilding, not with `magpie update`.
{
  lib,
  buildGoModule,
  fetchFromGitHub,
  ...
}:

buildGoModule rec {
  pname = "magpie";
  version = "0.1.7988";

  src = fetchFromGitHub {
    owner = "yetone";
    repo = "magpie";
    rev = "912fd2dd4afc4c2eb9f53d9da48f788337c03126"; # v0.1.7988
    # fetchzip recursive hash of the unpacked source tree (fetchFromGitHub's
    # default for public repos); not the hash of the .tar.gz bytes.
    hash = "sha256-TRkowJYG7VQ/V9oja6lvWM20pIj/okZOL3fFMeXzhqE=";
  };

  # SRI hash of the vendored dependencies (the recursive output of `go mod
  # vendor`, computed by buildGoModule) - not the hash of go.sum. Unchanged
  # across 0.1.5736..0.1.5899 (verified 2026-12-07); changed at 0.1.6631
  # (verified 2026-12-16 via the go-modules FOD mismatch) and again at
  # 0.1.7988 (verified 2026-12-29 via the go-modules FOD mismatch).
  vendorHash = "sha256-+EFUwKtV5OvQVaJ7SG/+NUdHrJfsuEqEYVRjPzKtZtE=";

  # Terminal-only build: no cgo, no WebKit/GTK. Cross-compiles cleanly and
  # avoids the broken WebKit rendering path on NVIDIA/Plasma/Wayland.
  env.CGO_ENABLED = "0";
  tags = [ "nogui" ];
  # Upstream vendors jsonschema v6 and yaml.v3 under third_party/ as full Go
  # module roots, wired in through go.mod `replace` directives. buildGoModule
  # scans all subdirectories and tries to build them as packages; restrict to
  # the main package to skip the third_party subtree.
  subPackages = [ "." ];

  # Upstream's tests shell out to hardcoded /bin/cat, /bin/mkdir and fetch
  # release URLs, so they cannot run in the build sandbox. The build itself is
  # unaffected.
  doCheck = false;

  # Upstream LDFLAGS; buildGoModule already adds -trimpath and -buildid=.
  ldflags = [
    "-s"
    "-w"
    "-X"
    "main.version=${version}"
  ];

  meta = with lib; {
    description = "One place to pick every AI agent's model (TUI/CLI, GUI disabled)";
    homepage = "https://usemagpie.ai";
    license = licenses.mit;
    mainProgram = "magpie";
    platforms = platforms.linux;
  };
}
