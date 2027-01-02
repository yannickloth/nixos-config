# Strata Inkling-2-Mini engine — the Inkling-2-Mini custom shape engine,
# built from `engine/src/inkling2/CMakeLists.txt`.
#
# Inkling-2-Mini is a "custom shape" (not a Qwen4 geometry header). It has
# its own CMake build, its own entrypoint name (strata-inkling), and its own
# component ID (strata-inkling). It reads its own vision encoder internally
# and carries no dependency on the main engine's ggml/llama-cpp backends.
#
# Usage from default.nix:
#   inklingComponent = callPackage ./inkling_engine.nix {
#     strataSrc = ...;
#     engineVersion = ...;
#     cudaArch = "86";
#     isCachyOS = false;
#   };
# The result is a derivation whose output is a directory containing
# strata-inkling, BUILD.json and engine-component.json — ready to be copied
# into the shape component folder.

{
  lib,
  stdenv,
  pkgs,
  cudaPackages,
  cmake,
  fetchFromGitHub,
  cudaArch ? "86",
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
  # Inkling component naming (shape_engine.py convention):
  componentId = "strata-inkling";

  # Inkling-2-Mini engine binary: builds from engine/src/inkling2/CMakeLists.txt.
  # This is a completely separate CMake tree from the main engine.
  # It uses its own vendored ZSTD and has a complex CUDA backend.
  inklingBin = stdenv.mkDerivation {
    pname = "strata-inkling";
    version = "${engineVersion}-inkling2";
    src = strataSrc;
    sourceRoot = "source";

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

    # Use configurePhase instead of cmakeFlags with -S, because Nix's cmake
    # integration treats -S<path> specially and mangles the path.
    #
    # STRATA_ENABLE_CUDA=ON is REQUIRED. engine/src/inkling2/CMakeLists.txt
    # declares the project as `LANGUAGES C CXX` only and wraps the whole CUDA
    # endpoint (strata_inkling_ep_cuda, INKLING_ENABLE_EP_CUDA) in
    # `if(STRATA_ENABLE_CUDA)`; the option is not defined in that file, so
    # without -D it is false and the build silently produces a CPU-only
    # binary (~1.7 MB, backend=cpu) that reads 1 tok/s and never opens a CUDA
    # context. The other shape engines pass this flag (shape_engine.nix), and
    # hy4 declares CUDA unconditionally in its project() line. Expect a
    # ~100 MB binary with the CUDA kernels linked in.
    configurePhase = ''
      cmake -Sengine/src/inkling2 -Bbuild \
        -DSTRATA_ENABLE_CUDA=ON \
        -DCMAKE_CUDA_ARCHITECTURES="${cudaArch}-real;${cudaArch}-virtual" \
        -DSTRATA_INK_CUDA_ARCHS=${cudaArch} \
        -DCMAKE_INSTALL_PREFIX=$out
    '';

    buildPhase = ''
      make -C build -j8 strata-inkling
    '';

    installPhase = ''
      mkdir -p $out/bin
      cp build/strata-inkling $out/bin/strata-inkling
      chmod 755 $out/bin/strata-inkling
    '';

    postFixup = ''
      mkdir -p $out/lib-driver
      ${lib.optionalString isCachyOS ''
        ln -sf /usr/lib/libcuda.so.1 $out/lib-driver/libcuda.so.1
        ln -sf /usr/lib/libnvidia-ml.so.1 $out/lib-driver/libnvidia-ml.so.1
      ''}
      patchelf --add-rpath $out/lib-driver $out/bin/strata-inkling
    '';

    meta = with lib; {
      description = "Strata Inkling-2-Mini engine (component: ${componentId})";
      homepage = "https://github.com/Niko1221/Strata";
      license = licenses.mit;
      platforms = platforms.linux;
      mainProgram = "strata-inkling";
    };
  };

  # The component folder name (same convention as the main engine).
  componentDirName = "${engineVersion}-linux-x86_64-cuda";

  # The component folder: entrypoint + BUILD.json + manifest.
  # Custom shapes (Inkling) embed their own picture reader, so no
  # vision_archs field is needed in BUILD.json.
  inklingComponent =
    pkgs.runCommand "strata-shape-inkling-${engineVersion}"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.coreutils
        ];
        buildInputs = [ inklingBin ];
      }
      ''
            dest=$out/${componentDirName}
            mkdir -p $dest

            # Copy entrypoint (custom shapes don't need configPatch).
            cp "${inklingBin}/bin/strata-inkling" "$dest/strata-inkling"
            chmod 755 "$dest/strata-inkling"

            # BUILD.json — custom shapes have no external picture reader dependency.
            python3 - "$dest" "${engineVersion}" "inkling2" "${cudaArch}" "${componentId}" <<'BUILDJSON'
        import json, sys
        dest, version, shape, arch, comp_id = sys.argv[1:]
        meta = {
            "version": version,
            "source": "nix",
            "archs": arch,
            "portable": True,
            "lib_dirs": [],
            "shape": shape,
        }
        with open(dest + "/BUILD.json", "w", encoding="utf-8") as f:
            json.dump(meta, f, indent=1)
        BUILDJSON

            # Manifest — schema 2 with "shape" field and shape-specific id/name.
            python3 - "$dest" "${componentId}" "${engineVersion}" "inkling2" "${cudaArch}" <<'MANIFEST'
        import hashlib, json, os, sys
        dest, comp_id, version, shape, arch = sys.argv[1:]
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
            "entrypoint": "strata-inkling",
            "files": files,
            "signature": None,
        }
        with open(os.path.join(dest, "engine-component.json"), "w", encoding="utf-8") as f:
            json.dump(manifest, f, indent=1)
            f.write("\n")
        MANIFEST
      '';

in
inklingComponent
