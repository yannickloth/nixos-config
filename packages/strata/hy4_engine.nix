# Strata Hy4-Flash engine — the Tencent Hy4-Flash shape engine, built
# from `engine/src/hy4flash/run/CMakeLists.txt`.
#
# This is NOT a geometry header — Hy4-Flash is a "custom shape" with its own
# CMake build, its own entrypoint name (strata-hy4), and its own component ID
# (strata-hy4). It reads its own vision encoder internally and carries no
# dependency on the main engine's ggml/llama-cpp backends.
#
# Usage from default.nix:
#   hy4Component = callPackage ./hy4_engine.nix {
#     strataSrc = ...;
#     engineVersion = ...;
#     cudaArch = "86";
#     isCachyOS = false;
#   };
# The result is a derivation whose output is a directory containing
# strata-hy4, BUILD.json and engine-component.json — ready to be copied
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
    rev = "v0.2.45";
    hash = "sha256-9Va1AdAC408UU6PrtbKXvifWyGRNl8S7FvhNkO0ppvk=";
  },
  engineVersion ? "0.1.97",
  isCachyOS ? false,
}:
let
  # Hy4 component naming (shape_engine.py convention):
  componentId = "strata-hy4";

  # Hy4-Flash engine binary: builds from engine/src/hy4flash/run/CMakeLists.txt.
  # This is a completely separate CMake tree from the main engine.
  # It uses ZSTD from third_party/zstd-dec (vendored) and links against
  # CUDA::cudart, CUDA::cublas, CUDA::cublasLt.
  hy4Bin = stdenv.mkDerivation {
    pname = "strata-hy4";
    version = "${engineVersion}-hy4";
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

    # (The 0.1.96 CUDA fix — capping the MT=16 GGUF MoE decode dispatch, which
    # needs 0xCC00 bytes of static __shared__ against ptxas's 0xC000 cap —
    # landed upstream at 0.1.97/v0.2.45 as HY4_MOE_DEC_MAXM 8 under HY4_CUDA,
    # with the MT=16 launches guarded by #if !HY4_CUDA. The old local
    # postPatch is gone; upstream's guard supersedes it.)

    postPatch = ''
      # Upstream bug at v0.2.45 (engine 0.1.97): k_router_topk_w32 takes 10
      # parameters — the last four defaulted (ex_layer, rec, route_prior,
      # ex_res). Every hy4_graph.hip.h call site passes all ten, but the MTP
      # fallback call site in hy4_mtp.hip.h passes only eight, and
      # hipLaunchKernelGGL is redefined through the gpu_launch() function-
      # pointer template, where C++ default arguments do not apply: nvcc
      # rejects the instantiation ("too few arguments in function call").
      # Pass the two missing arguments explicitly — the same values their
      # defaults would supply. Drop this patch once upstream fixes the call
      # site (main carried no fix as of 233fe3b, 2026-12-29).
      substituteInPlace engine/src/hy4flash/run/hy4_mtp.hip.h \
        --replace-fail \
        'MOE_TOPK, c.routed_scale, (const uint4*)nullptr, (uint4*)nullptr);' \
        'MOE_TOPK, c.routed_scale, (const uint4*)nullptr, (uint4*)nullptr, 0.0f, (const uint4*)nullptr);'
    '';

    # Use configurePhase instead of cmakeFlags with -S, because Nix's cmake
    # integration treats -S<path> specially and mangles the path.
    configurePhase = ''
      cmake -Sengine/src/hy4flash/run -Bbuild \
        -DCMAKE_CUDA_ARCHITECTURES="${cudaArch}-real;${cudaArch}-virtual" \
        -DSTRATA_HY4_DISTRIBUTED=OFF \
        -DCMAKE_INSTALL_PREFIX=$out
    '';

    buildPhase = ''
      make -C build -j8 strata-hy4
    '';

    installPhase = ''
      mkdir -p $out/bin
      cp build/strata-hy4 $out/bin/strata-hy4
      chmod 755 $out/bin/strata-hy4
    '';

    postFixup = ''
      mkdir -p $out/lib-driver
      ${lib.optionalString isCachyOS ''
        ln -sf /usr/lib/libcuda.so.1 $out/lib-driver/libcuda.so.1
        ln -sf /usr/lib/libnvidia-ml.so.1 $out/lib-driver/libnvidia-ml.so.1
      ''}
      patchelf --add-rpath $out/lib-driver $out/bin/strata-hy4
    '';

    meta = with lib; {
      description = "Strata Hy4-Flash engine (Tencent Hy4 shape, component: ${componentId})";
      homepage = "https://github.com/Niko1221/Strata";
      license = licenses.mit;
      platforms = platforms.linux;
      mainProgram = "strata-hy4";
    };
  };

  # The component folder name (same convention as the main engine).
  componentDirName = "${engineVersion}-linux-x86_64-cuda";

  # The component folder: entrypoint + BUILD.json + manifest.
  # Custom shapes (Hy4, Inkling) embed their own picture reader, so no
  # vision_archs field is needed in BUILD.json.
  hy4Component =
    pkgs.runCommand "strata-shape-hy4-${engineVersion}"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.coreutils
        ];
        buildInputs = [ hy4Bin ];
      }
      ''
            dest=$out/${componentDirName}
            mkdir -p $dest

            # Copy entrypoint (custom shapes don't need configPatch).
            cp "${hy4Bin}/bin/strata-hy4" "$dest/strata-hy4"
            chmod 755 "$dest/strata-hy4"

            # BUILD.json — custom shapes have no external picture reader dependency.
            python3 - "$dest" "${engineVersion}" "hy4" "${cudaArch}" "${componentId}" <<'BUILDJSON'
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
            python3 - "$dest" "${componentId}" "${engineVersion}" "hy4" "${cudaArch}" <<'MANIFEST'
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
            "entrypoint": "strata-hy4",
            "files": files,
            "signature": None,
        }
        with open(os.path.join(dest, "engine-component.json"), "w", encoding="utf-8") as f:
            json.dump(manifest, f, indent=1)
            f.write("\n")
        MANIFEST
      '';

in
hy4Component
