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
  runCommand,
  writeText,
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
  version = "1.0.4";

  # Pin: v1.0.4 (2026-12-14), commit 3158e0779add.
  # Uses fetchurl + mkDerivation to unpack (not fetchFromGitHub) because the
  # pinned hash matches the raw GitHub tarball; fetchFromGitHub normalizes the
  # archive (strips .git, resets timestamps) which changes the content and
  # breaks the fixed-output. We extract the tarball in a lightweight derivation
  # so uv2nix gets a directory at workspaceRoot.
  src = stdenv.mkDerivation {
    name = "hermes-agent-source";
    src = fetchurl {
      url = "https://github.com/NousResearch/hermes-agent/archive/3158e0779add50282a6fa69e16e4eb2a26a9a623.tar.gz";
      hash = "sha256-dKVylStk9m3acB0crz4XHtwiTdUldBWLZmVCd0e8wnQ=";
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
      nativeBuildInputs =
        (old.nativeBuildInputs or [ ]) ++ (final.resolveBuildSystem { setuptools = [ ]; });
    });
    python-olm = prev.python-olm.overrideAttrs (old: {
      nativeBuildInputs =
        (old.nativeBuildInputs or [ ])
        ++ (final.resolveBuildSystem {
          setuptools = [ ];
          cffi = [ ];
        });
    });
  };

  # requires-python = ">=3.11,<3.15", but the pinned release's uv.lock narrows
  # the resolution to supported-markers = ["python_full_version >= '3.14'"], and
  # uv2nix asserts the build environment satisfies one of them — so the base
  # interpreter must be 3.14. (The old 3.11 pin existed only for tflite-runtime's
  # cp311-only wheels; upstream dropped tflite-runtime from the lock.)
  pythonSet = (callPackage pyproject-nix.build.packages { python = python314; }).overrideScope (
    lib.composeManyExtensions [
      pyproject-build-systems.overlays.wheel
      pyprojectOverlay
      pyprojectOverrides
    ]
  );

  # NOTE (verified 2026-10-21): uv2nix's `workspace.deps.all.<pkg>` is the list
  # of *extra/group names* declared in the package's pyproject — uv2nix
  # (uv2nix source, lib/workspace.nix lines 273-277 - that file is in the
  # uv2nix input, not in this repo) maps `attrNames optional-dependencies ++
  # attrNames dev-dependencies` — not a list of expanded package names. So
  # subtracting the extra names below really does disable those extras:
  # upstream pyproject.toml declares feishu/kittentts as
  # [project.optional-dependencies] keys.
  depsSelection = workspace.deps.all // {
    hermes-agent = lib.subtractLists [
      "dingtalk"
      "feishu"
      "kittentts"
    ] workspace.deps.all.hermes-agent;
  };

  virtualenv = pythonSet.mkVirtualEnv "hermes-agent-env" depsSelection;

  # Hermes 1.0 resolves its bundled resources through package-manager wrapper
  # environment variables (HERMES_BUNDLED_SKILLS, HERMES_OPTIONAL_SKILLS,
  # HERMES_BUNDLED_PLUGINS, HERMES_BUNDLED_LOCALES): the wheel does not carry
  # them onto the store. Keep the four source directories in their own store
  # paths and expose them the same way upstream's Nix package does.
  bundledSkills = lib.cleanSourceWith {
    src = src + "/skills";
    filter = path: _type: !(lib.hasInfix "/index-cache/" path) && !(lib.hasInfix "/__pycache__/" path);
  };
  bundledOptionalSkills = lib.cleanSourceWith {
    src = src + "/optional-skills";
    filter = path: _type: !(lib.hasInfix "/index-cache/" path) && !(lib.hasInfix "/__pycache__/" path);
  };
  bundledPlugins = lib.cleanSourceWith {
    src = src + "/plugins";
    filter = path: _type: !(lib.hasInfix "/__pycache__/" path);
  };
  bundledLocales = lib.cleanSource (src + "/locales");

  # The new upstream assembler validates a pm-runtime descriptor even in the
  # referenced placement we use. It only needs the prepared interpreter/site
  # paths; the application's dependencies stay in the uv2nix venv.
  pmRuntime = runCommand "hermes-pm-runtime" { } ''
    mkdir -p $out
    ln -s ${virtualenv}/bin/python3 $out/python
    ln -s ${virtualenv}/${python314.sitePackages} $out/site-packages
    printf '%s\n' '{"python":"python","sitePackages":"site-packages"}' > $out/pm-runtime.json
  '';

  installStamp = writeText "hermes-install-stamp.json" (
    builtins.toJSON {
      schemaVersion = 2;
      commit = "3158e0779add50282a6fa69e16e4eb2a26a9a623";
      commitDate = null;
      branch = null;
      dirty = false;
      builtAt = null;
      baseVersion = version;
      displayVersion = version;
      distance = 0;
      source = "nix";
      distribution = "nix";
      pmRuntime = toString pmRuntime;
      pythonPath = [ "${virtualenv}/${python314.sitePackages}" ];
      updateMechanism = "external";
      payload = "bootstrap";
      tag = null;
    }
  );

  # Upstream's 1.0 assembler (scripts/build/agent.py) builds the command
  # wrappers, resource symlinks and environment map from one descriptor.
  agentInputs = writeText "hermes-agent-inputs.json" (
    builtins.toJSON {
      project = "${src}/pyproject.toml";
      code = "${virtualenv}/${python314.sitePackages}";
      repo = "share/hermes-agent";
      placement = "references";
      target = "linux-x64";
      python = "${virtualenv}/bin/python3";
      site_packages = "${virtualenv}/${python314.sitePackages}";
      environment = toString virtualenv;
      pm_runtime = toString pmRuntime;
      command_dir = "${virtualenv}/bin";
      resources = {
        skills = toString bundledSkills;
        optional-skills = toString bundledOptionalSkills;
        plugins = toString bundledPlugins;
        locales = toString bundledLocales;
      };
      stamp = toString installStamp;
    }
  );
in
stdenv.mkDerivation {
  pname = "hermes-agent";
  inherit version;

  dontUnpack = true;
  dontBuild = true;
  nativeBuildInputs = [
    makeWrapper
    python314
  ];

  installPhase = ''
    runHook preInstall

    PYTHONPATH=${src} ${python314}/bin/python3 -m scripts.build.agent \
      --inputs ${agentInputs} --out "$out"

    makeAgentWrapper() {
      local source="$1" destination="$2"
      shift 2
      makeWrapper "$source" "$out/$destination" "$@" \
        --suffix PATH : ${
          lib.makeBinPath [
            git
            ripgrep
            ffmpeg
          ]
        } \
        --set-default HERMES_BIN "$out/bin/hermes"
    }
    ${python314}/bin/python3 - "$out/command-map.json" > "$TMPDIR/agent-wrappers.sh" <<'PY'
    import json, shlex, sys

    with open(sys.argv[1]) as handle:
        description = json.load(handle)
    env = [arg for key, value in sorted(description["env"].items())
           for arg in ("--set", key, value)]
    for command in description["commands"].values():
        print(shlex.join(["makeAgentWrapper", command["source"], command["destination"], *env]))
    PY
    source "$TMPDIR/agent-wrappers.sh"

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
