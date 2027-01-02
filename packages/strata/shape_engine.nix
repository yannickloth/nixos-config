# Strata shape engine — the same C++ source compiled for a different model
# geometry (`-DSTRATA_GEOMETRY=<shape>`).
#
# Each shape is a self-contained component that lives under
# `<components>/shapes/<shape>/engine/<version>-<platform>-<backend>/`.
# It has its own manifest (schema 2, with `"shape": "<name>"`) so the Strata
# engine's scan (which only looks in `components/engine/`) never sees it.
#
# Available geometry headers in the v0.2.49 tag:
#   flash_next  (the default engine, already built in engine.nix)
#   q4_lite     (compact Qwen4, ~7 GB VRAM)
#   q4_mid      (medium Qwen4, ~12 GB VRAM)
#   q4_big      (large Qwen4, ~18 GB VRAM)
#   q4_deep     (deep Qwen4, ~28 GB VRAM)
#   inkling2    (Inkling-2-Mini, custom entrypoint strata-inkling, embeds
#                its own picture reader)
#
# Hy4-Flash is a completely separate repo/engine and stays feed-only.
#
# Usage from default.nix:
#   shapeEngine = callPackage ./shape_engine.nix {
#     shape = "q4_lite";
#     inherit strataSrc engineVersion cudaArch;
#   };
# The result is a derivation whose output is a directory containing the
# entrypoint, BUILD.json and engine-component.json — ready to be copied
# into the shape component folder.

{
  lib,
  stdenv,
  pkgs,
  cudaPackages,
  cmake,
  fetchFromGitHub,
  cudaArch ? "86",
  shape ? null,
  strataSrc ? fetchFromGitHub {
    owner = "Niko1221";
    repo = "Strata";
    rev = "v0.2.49";
    hash = "sha256-u3WBWG3Se59PzFZBmrz0DJoHCJvEdBcX5we4Ii1i+IA=";
  },
  engineVersion ? "0.1.101",
  isCachyOS ? false,
}:
let
  # Shape validation — lib.assertMsg throws on failure and returns a value.
  _check1 = lib.assertMsg (shape != null) "shape_engine.nix: 'shape' must be set";
  _check2 =
    lib.assertMsg (builtins.match "^[a-z][a-z0-9_]{1,21}[a-z0-9]$" shape != null)
      "shape_engine.nix: shape must be a valid geometry name (lowercase, digits, underscore, like q4_lite): ${shape}";

  # Nix is lazy: a `let` binding that nothing evaluates never runs, so the two
  # asserts above throw *nothing* - a bad `shape` reaches the build with no
  # message. They must be forced, and forcing a LIST forces only its spine, not
  # its elements (measured with the pinned nix: `builtins.seq [ (throw "x") ] true`
  # is `true`, `builtins.seq (throw "x") true` throws), so the guards are chained
  # one seq inside the other. This is read in `version`, which
  # stdenv.mkDerivation always evaluates (measured: a derivation whose `version`
  # throws fails to evaluate).
  checksForced = builtins.seq _check1 (builtins.seq _check2 true);

  # --- Naming conventions from upstream shape_engine.py ---
  componentId =
    if shape == "inkling2" then
      "strata-inkling"
    else
      "strata-${builtins.replaceStrings [ "_" ] [ "-" ] shape}";
  entrypoint = if shape == "inkling2" then "strata-inkling" else "strata";
  hasCustomReader = shape == "inkling2";

  # Shape engine binary: same CUDA build as engine.nix, plus -DSTRATA_GEOMETRY.
  engineBin = stdenv.mkDerivation {
    pname = "strata-engine-${shape}";
    version = if checksForced then "${engineVersion}-${shape}" else throw "unreachable";
    src = strataSrc;
    sourceRoot = "source/engine";

    inherit (cudaPackages) stdenv;
    nativeBuildInputs = [
      cmake
      cudaPackages.cuda_nvcc
      pkgs.autoAddDriverRunpath
      pkgs.patchelf
    ];
    buildInputs = [
      cudaPackages.cuda_cudart
      cudaPackages.libcublas
    ];

    buildFlags = [ entrypoint ];

    cmakeFlags = [
      (lib.cmakeBool "STRATA_ENABLE_CUDA" true)
      (lib.cmakeBool "STRATA_BUILD_TESTS" false)
      (lib.cmakeBool "STRATA_NATIVE_EXPERTS" true)
      (lib.cmakeBool "STRATA_PORTABLE" true)
      (lib.cmakeBool "STRATA_Q6K_EXPERTS" true)
      (lib.cmakeFeature "CMAKE_CUDA_ARCHITECTURES" "${cudaArch}-real;${cudaArch}-virtual")
      "-DSTRATA_GEOMETRY=${shape}"
    ];

    installPhase = ''
      runHook preInstall
      install -Dm755 ${entrypoint} $out/bin/${entrypoint}
      runHook postInstall
    '';

    postFixup = ''
      mkdir -p $out/lib-driver
      ${lib.optionalString isCachyOS ''
        ln -sf /usr/lib/libcuda.so.1 $out/lib-driver/libcuda.so.1
        ln -sf /usr/lib/libnvidia-ml.so.1 $out/lib-driver/libnvidia-ml.so.1
      ''}
      patchelf --add-rpath $out/lib-driver $out/bin/${entrypoint}
    '';

    meta = with lib; {
      description = "Strata engine for ${shape} geometry (component: ${componentId})";
      homepage = "https://github.com/Niko1221/Strata";
      license = licenses.mit;
      platforms = platforms.linux;
      mainProgram = entrypoint;
    };
  };

  # The component folder name (same convention as the main engine).
  componentDirName = "${engineVersion}-linux-x86_64-cuda";

  # The component folder: entrypoint + BUILD.json + manifest.
  # This is the same layout upstream's package_engine.py --shape produces.
  shapeComponent =
    pkgs.runCommand "strata-shape-${shape}-${engineVersion}"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.coreutils
        ];
        buildInputs = [ engineBin ];
        # The shape guards are exposed so they can be *tested* without building
        # anything: `<pkg>.passthru.shapeChecks` forces them (true), and a bad
        # shape throws there. `version` already forces them for the build; this is
        # the probe handle, measured with `callPackage … { shape = "Q4_lite";
        # }.passthru.shapeChecks`.
        passthru.shapeChecks = checksForced;
      }
      ''
            dest=$out/${componentDirName}
            mkdir -p $dest

            # Copy entrypoint (no wrapper: shape engines don't need configPatch).
            cp "${engineBin}/bin/${entrypoint}" "$dest/${entrypoint}"
            chmod 755 "$dest/${entrypoint}"

            # BUILD.json — shape engines have a "shape" field; custom readers
            # (inkling2) embed their reader so no vision_archs needed.
            python3 - "$dest" "${engineVersion}" "${shape}" "${cudaArch}" "${componentId}" "${lib.boolToString hasCustomReader}" <<'BUILDJSON'
        import json, sys
        dest, version, shape, arch, comp_id, custom_reader = sys.argv[1:]
        meta = {
            "version": version,
            "source": "nix",
            "archs": arch,
            "portable": True,
            "lib_dirs": [],
            "shape": shape,
        }
        if custom_reader != "true":
            meta["vision_archs"] = arch
        with open(dest + "/BUILD.json", "w", encoding="utf-8") as f:
            json.dump(meta, f, indent=1)
        BUILDJSON

            # Manifest — schema 2 with "shape" field and shape-specific id/name.
            python3 - "$dest" "${componentId}" "${engineVersion}" "${shape}" "${cudaArch}" "${entrypoint}" <<'MANIFEST'
        import hashlib, json, os, sys
        dest, comp_id, version, shape, arch, entry = sys.argv[1:]
        files = []
        for name in sorted(os.listdir(dest)):
            path = os.path.join(dest, name)
            if name == "engine-component.json" or not os.path.isfile(path):
                continue
            with open(path, "rb") as f:
                data = f.read()
            files.append({"path": name, "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)})
        manifest = {
            "schema_version": 2,
            "id": comp_id,
            "name": comp_id,
            "version": version,
            "platform": "linux-x86_64",
            "backend": "cuda",
            "archs": ["sm_" + arch, "compute_" + arch],
            "shape": shape,
            "min_driver": {"nvidia": "575.51"},
            "build_id": "nix-" + version + "-cuda12",
            "entrypoint": entry,
            "files": files,
            "signature": None,
        }
        with open(os.path.join(dest, "engine-component.json"), "w", encoding="utf-8") as f:
            json.dump(manifest, f, indent=1)
            f.write("\n")
        MANIFEST
      '';

in
shapeComponent
