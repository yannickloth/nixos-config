# Strata NemoChonk-Nano-95B-A7B engine — the Mistral 5 NemoChonk custom shape
# engine, built from `engine/src/nemochonk/CMakeLists.txt`.
#
# NemoChonk-Nano-95B-A7B is a "custom shape" with its own CMake build, its own
# entrypoint name (`strata-nemochonk`), and its own component ID
# (`strata-nemochonk`). It reads pictures through its own vision reader and
# carries no dependency on the main engine's ggml/llama-cpp backends.
#
# Upstream 0.2.42 first shipped the PR #10138 engine tree (build.py's "pr"
# dialect); 0.2.44 keeps the same tree shape (its 4-vendor GSQ-RCO pass added
# ncx_topk_par.cuh and tuned the ncx kernels) and the shipped program is still
# the `ncx` target, the .strata v3.1 pack runtime. The standalone build has
# CMAKE_CUDA_ARCHITECTURES (not NEMOCHONK_CUDA) and the release script copies
# it to `strata-nemochonk` and sets NCX_FLEET_RPATH=OFF; this package does the
# same. The `strata-nemochonk` CMake target in the same tree is the older
# nc_main runner and is not the program Control starts.
#
# Usage from default.nix:
#   nemochonkComponent = callPackage ./nemochonk_engine.nix {
#     strataSrc = ...;
#     engineVersion = ...;
#     cudaArch = "86";
#     isCachyOS = false;
#   };
# The result is a derivation whose output is a directory containing
# strata-nemochonk, BUILD.json and engine-component.json — ready to be copied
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
  componentId = "strata-nemochonk";

  # NemoChonk engine binary: built from engine/src/nemochonk (CUDA + AVX2).
  # The shipped target is `ncx` (the .strata v3.1 pack runtime, and the GGUF
  # path added in 0.2.42); it prints `strata-nemochonk <version> ...`.
  nemochonkBin = stdenv.mkDerivation {
    pname = "strata-nemochonk";
    version = engineVersion;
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

    # Use configurePhase instead of cmakeFlags with -S, because Nix's cmake
    # integration treats -S<path> specially and mangles the path.
    configurePhase = ''
      cmake -S src/nemochonk -B build \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_CUDA_ARCHITECTURES="${cudaArch}-real;${cudaArch}-virtual" \
        -DNCX_FLEET_RPATH=OFF \
        -DCMAKE_INSTALL_PREFIX=$out
    '';

    buildPhase = ''
      cmake --build build --target ncx -j8
    '';

    installPhase = ''
      install -Dm755 build/ncx $out/bin/strata-nemochonk
    '';

    postFixup = ''
      mkdir -p $out/lib-driver
      ${lib.optionalString isCachyOS ''
        ln -sf /usr/lib/libcuda.so.1 $out/lib-driver/libcuda.so.1
        ln -sf /usr/lib/libnvidia-ml.so.1 $out/lib-driver/libnvidia-ml.so.1
      ''}
      patchelf --add-rpath $out/lib-driver $out/bin/strata-nemochonk
    '';

    meta = with lib; {
      description = "Strata NemoChonk-Nano-95B-A7B engine (component: ${componentId})";
      homepage = "https://github.com/Niko1221/Strata";
      license = licenses.mit;
      platforms = platforms.linux;
      mainProgram = "strata-nemochonk";
    };
  };

  # The component folder name (same convention as the main engine).
  componentDirName = "${engineVersion}-linux-x86_64-cuda";

  # The component folder: entrypoint + BUILD.json + manifest.
  # NemoChonk embeds its own picture reader, so no vision_archs field is needed
  # in BUILD.json.
  nemochonkComponent =
    pkgs.runCommand "strata-shape-nemochonk-${engineVersion}"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.coreutils
        ];
        buildInputs = [ nemochonkBin ];
      }
      ''
            dest=$out/${componentDirName}
            mkdir -p $dest

            cp "${nemochonkBin}/bin/strata-nemochonk" "$dest/strata-nemochonk"
            chmod 755 "$dest/strata-nemochonk"

            # BUILD.json — custom shapes have no external picture reader dependency.
            python3 - "$dest" "${engineVersion}" "nemochonk" "${cudaArch}" "${componentId}" <<'BUILDJSON'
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
            python3 - "$dest" "${componentId}" "${engineVersion}" "nemochonk" "${cudaArch}" <<'MANIFEST'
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
            "entrypoint": "strata-nemochonk",
            "files": files,
            "signature": None,
        }
        with open(os.path.join(dest, "engine-component.json"), "w", encoding="utf-8") as f:
            json.dump(manifest, f, indent=1)
            f.write("\n")
        MANIFEST
      '';

in
nemochonkComponent
