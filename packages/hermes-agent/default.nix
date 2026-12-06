# hermes-agent (Nous Research) — packaged from upstream's uv.lock via uv2nix.
# The project exact-pins every dependency (supply-chain hardening), so a
# hand-written python3Packages expression would rot immediately; building the
# virtualenv from the locked PyPI set keeps the pins exact and reviewable.
#
# Extras are installed eagerly from the lock (lazy pip installs cannot work
# against the read-only Nix store). The Chinese enterprise-messaging extras
# (dingtalk, feishu) are excluded deliberately — everything general-purpose
# (MCP, dashboard, google, messaging, voice, wake, ...) is in.
#
# kittentts is excluded too: it is the only extra that reaches the GPU stack
# (kittentts -> spacy -> spacy-curated-transformers -> torch -> triton ->
# nvidia-*), and those PyPI CUDA wheels (a CUDA-12/13 mix whose libs live in
# non-standard site-packages/nvidia/*/lib dirs) fail uv2nix's auto-patchelf
# ("could not satisfy libcublas.so.13"). The previous pin (2026.9.14) had no
# kittentts and no torch at all, so dropping it restores that dependency
# surface and keeps the closure ~6 GiB smaller. Re-include it only together
# with CUDA overrides that add nixpkgs cudaPackages.libcublas/libcusparse/
# libnvjitlink to the corresponding nvidia-* wheels' nativeBuildInputs.
# See https://discourse.nixos.org/t/72028.
{
  lib,
  stdenv,
  makeWrapper,
  callPackage,
  python314,
  fetchurl,
  git,
  ripgrep,
  ffmpeg,
  onnxruntime,
  uv2nix,
  pyproject-nix,
  pyproject-build-systems,
}:

let
  # Pin: v0.23.6 (2026-12-02).
  # Uses fetchurl + mkDerivation to unpack (not fetchFromGitHub) because the
  # pinned hash matches the raw GitHub tarball; fetchFromGitHub normalizes the
  # archive (strips .git, resets timestamps) which changes the content and
  # breaks the fixed-output. We extract the tarball in a lightweight derivation
  # so uv2nix gets a directory at workspaceRoot.
  src = stdenv.mkDerivation {
    name = "hermes-agent-source";
    src = fetchurl {
      url = "https://github.com/NousResearch/hermes-agent/archive/da946250c0b2007b2a0b04efe51815849fa63ed3.tar.gz";
      hash = "sha256-b6IvEkbGtgFwlvHoS8C0fd6cDS/qyqtaVOUKL8qOuKw==";
      # GitHub rate-limits the unauthenticated sandbox download (HTTP 429) on
      # CI runners. See lib.fetchRetryOpts.
      curlOpts = (import ../../lib).fetchRetryOpts;
    };
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      mkdir -p $out
      tar xzf $src -C $out --strip-components=1
      runHook postInstall
    '';
  };

  workspace = uv2nix.lib.workspace.loadWorkspace { workspaceRoot = src; };

  # Prefer prebuilt manylinux wheels; a handful of sdists still build via
  # pyproject-build-systems.
  pyprojectOverlay = workspace.mkPyprojectOverlay { sourcePreference = "wheel"; };

  # Upstream's setup.py refuses plain wheel builds ("Hermes is distributed via
  # the shell installer, Docker image, or Nix") and expects packagers to set
  # HERMES_NIX_BUILD=1 — the Nix path it documents for uv2nix builds.
  pyprojectOverrides = final: prev: {
    hermes-agent = prev.hermes-agent.overrideAttrs (old: {
      env = (old.env or { }) // {
        HERMES_NIX_BUILD = "1";
      };
    });
    # The manylinux wheel bundles most native libs but expects a system
    # libonnxruntime.so (it does not ship one).
    sherpa-onnx = prev.sherpa-onnx.overrideAttrs (old: {
      buildInputs = (old.buildInputs or [ ]) ++ [ onnxruntime ];
    });
    # Several upstream sdists use setuptools as their build backend but omit it
    # from build-system.requires, so uv2nix's build environment lacks it. Provide
    # it explicitly for the affected packages.
    pilk = prev.pilk.overrideAttrs (old: {
      nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ (final.resolveBuildSystem { setuptools = [ ]; });
    });
    python-olm = prev.python-olm.overrideAttrs (old: {
      nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ (final.resolveBuildSystem { setuptools = [ ]; });
    });
  };

  # requires-python = ">=3.11,<3.15", but the pinned release's uv.lock narrows
  # the resolution to supported-markers = ["python_full_version >= '3.14'"], and
  # uv2nix asserts the build environment satisfies one of them — so the base
  # interpreter must be 3.14. (The old 3.11 pin existed only for tflite-runtime's
  # cp311-only wheels; upstream dropped tflite-runtime from the lock.)
  pythonSet =
    (callPackage pyproject-nix.build.packages { python = python314; }).overrideScope (
      lib.composeManyExtensions [
        pyproject-build-systems.overlays.wheel
        pyprojectOverlay
        pyprojectOverrides
      ]
    );

  # NOTE (verified 2026-10-21): uv2nix's `workspace.deps.all.<pkg>` is the list
  # of *extra/group names* declared in the package's pyproject — uv2nix
  # (uv2nix source, lib/workspace.nix lines 273-277 - that file is in the uv2nix
  # input, not in this repo) maps `attrNames optional-dependencies ++
  # attrNames dev-dependencies` — not a list of expanded package names. So
  # subtracting the extra names below really does disable those extras:
  # upstream pyproject.toml declares kittentts/dingtalk/feishu as
  # [project.optional-dependencies] keys.
  depsSelection = workspace.deps.all // {
    hermes-agent = lib.subtractLists [ "dingtalk" "feishu" "kittentts" ] workspace.deps.all.hermes-agent;
  };

  virtualenv = pythonSet.mkVirtualEnv "hermes-agent-env" depsSelection;
in
stdenv.mkDerivation {
  pname = "hermes-agent";
  version = "0.23.6";

  dontUnpack = true;
  dontBuild = true;
  nativeBuildInputs = [ makeWrapper ];

  installPhase = ''
    runHook preInstall
    mkdir -p $out/bin
    for f in hermes hermes-agent hermes-acp; do
      makeWrapper ${virtualenv}/bin/$f $out/bin/$f \
        --prefix PATH : ${
          lib.makeBinPath [
            git
            ripgrep
            ffmpeg
          ]
        }
    done
    runHook postInstall
  '';

  meta = with lib; {
    description = "The self-improving AI agent by Nous Research";
    homepage = "https://hermes-agent.nousresearch.com/";
    license = licenses.mit;
    mainProgram = "hermes";
    platforms = platforms.linux;
  };
}
