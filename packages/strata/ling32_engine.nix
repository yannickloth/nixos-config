# Strata Ling-3.2-Air engine — the inclusionAI Ling-3.2-Air (bailing_moe_v3,
# .strata v1.1) custom shape engine, built from `engine/src/ling32/CMakeLists.txt`.
#
# Ling32 is a "custom shape" like Hy4-Flash and Inkling-2-Mini: it has its own
# program (`strata-ling32`), its own component id (`strata-ling32`), and its
# own CMake build. This mirrors upstream's `tools/packaging/ling32/build_linux.sh`
# (CUDA 12 lane): LING32_CUDA=ON, bundled zstd decoder, sm_86, CUDA runtime shared.
#
# Usage from default.nix:
#   ling32Component = callPackage ./ling32_engine.nix {
#     inherit strataSrc engineVersion cudaArch isCachyOS;
#   };
# The result is a derivation whose output is a directory containing
# strata-ling32, BUILD.json and engine-component.json — ready to be copied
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
  componentId = "strata-ling32";

  ling32Bin = stdenv.mkDerivation {
    pname = "strata-ling32";
    version = engineVersion;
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
    ];

    configurePhase = ''
      cmake -S engine/src/ling32 -B build \
        -DCMAKE_BUILD_TYPE=Release \
        -DLING32_CUDA=ON \
        -DLING32_VENDORED_ZSTD=ON \
        -DLING32_CUDA_ARCH="${cudaArch}-real;${cudaArch}-virtual" \
        -DCMAKE_INSTALL_PREFIX=$out
    '';

    buildPhase = ''
      make -C build -j8 strata-ling32
    '';

    installPhase = ''
      mkdir -p $out/bin
      cp build/strata-ling32 $out/bin/strata-ling32
      chmod 755 $out/bin/strata-ling32
    '';

    postFixup = ''
      mkdir -p $out/lib-driver
      ${lib.optionalString isCachyOS ''
        ln -sf /usr/lib/libcuda.so.1 $out/lib-driver/libcuda.so.1
        ln -sf /usr/lib/libnvidia-ml.so.1 $out/lib-driver/libnvidia-ml.so.1
      ''}
      patchelf --add-rpath $out/lib-driver $out/bin/strata-ling32
    '';

    meta = with lib; {
      description = "Strata Ling-3.2-Air engine (component: ${componentId})";
      homepage = "https://github.com/Niko1221/Strata";
      license = licenses.mit;
      platforms = platforms.linux;
      mainProgram = "strata-ling32";
    };
  };

  componentDirName = "${engineVersion}-linux-x86_64-cuda";

  ling32Component =
    pkgs.runCommand "strata-shape-ling32-${engineVersion}"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.coreutils
        ];
        buildInputs = [ ling32Bin ];
      }
      ''
            dest=$out/${componentDirName}
            mkdir -p $dest

            cp "${ling32Bin}/bin/strata-ling32" "$dest/strata-ling32"
            chmod 755 "$dest/strata-ling32"

            python3 - "$dest" "${engineVersion}" "ling32" "${cudaArch}" "${componentId}" <<'BUILDJSON'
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

            python3 - "$dest" "${componentId}" "${engineVersion}" "ling32" "${cudaArch}" <<'MANIFEST'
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
            "entrypoint": "strata-ling32",
            "files": files,
            "signature": None,
        }
        with open(os.path.join(dest, "engine-component.json"), "w", encoding="utf-8") as f:
            json.dump(manifest, f, indent=1)
            f.write("\n")
        MANIFEST
      '';

in
ling32Component
