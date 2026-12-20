# GPU-unlock firmware for NVIDIA Ampere / Ada Lovelace.
#
# Runs the upstream repo's own extraction pipeline on the two NVIDIA 610.43.03
# inputs. This is the same code the PKGBUILD and debian/rules use, so the
# resulting firmware blobs are byte-identical to what the official packages
# ship. Only the four firmware files needed by the GA10x family (GA104/6 —
# i.e. RTX 3060) are installed, plus the NVIDIA license agreement.
#
# Pinned NVIDIA sources: both are downloaded directly from NVIDIA over HTTPS
# and integrity-checked with SHA256. The values are the same hashes pinned in
# the upstream Arch PKGBUILD and RPM spec.
#
# Licensing: the blobs are NVIDIA proprietary firmware, extracted unchanged.
# Upstream licenses its firmware package `LicenseRef-NVIDIA` (see
# packaging/rpm/gpu-unlock.spec); the closest nixpkgs class is
# unfreeRedistributable. The NVIDIA Driver License Agreement is installed
# alongside the blobs, as upstream does (firmware/NOTICE.md).
{
  lib,
  stdenv,
  fetchFromGitHub,
  fetchurl,
  python3,
  zstd,
}:

let
  nvSource = fetchurl {
    url = "https://download.nvidia.com/XFree86/NVIDIA-kernel-module-source/NVIDIA-kernel-module-source-610.43.03.tar.xz";
    sha256 = "7e118923c7a23edc36114d63273a46e3e04e9af98695a42203e7ac2dfe9fc1dc";
  };
  nvInstaller = fetchurl {
    url = "https://download.nvidia.com/XFree86/Linux-x86_64/610.43.03/NVIDIA-Linux-x86_64-610.43.03-no-compat32.run";
    sha256 = "e084451db730a6df29d3d74f655749c4d236e3c945f7d94b5205e84318fe2f90";
  };
in
stdenv.mkDerivation {
  pname = "gpu-unlock-firmware";
  version = "610.43.03";

  # The upstream repo provides the extraction scripts and Makefile.
  # Pinned to a commit, not to a branch ref: a floating `refs/heads/main`
  # breaks the build on every upstream push (hash mismatch) instead of
  # tracking changes. Bump rev and re-run nix-prefetch-git together.
  src = fetchFromGitHub {
    owner = "Zagitta";
    repo = "gpu-unlock";
    rev = "7eb51bccae0a0b7e599e084d971170e9a1e82d0c";
    sha256 = "sha256-1KD/J1S1uyI5GGoTwQ1cU/sXeEKlG54exSvi6U+j73M=";
  };

  # extract_gsp.py streams the makeself installer through `zstd -dc` in a
  # subprocess; tar's xz support is linked in, so no xz binary is needed.
  nativeBuildInputs = [ python3 zstd ];

  # The two NVIDIA artifacts, placed where the Makefile's `firmware` target
  # expects them (canonical filenames under INPUTS).
  inputsDir = "inputs";

  # The Makefile's firmware target stages its work in $(ASSETS).src, so
  # ASSETS must point inside the build directory — never $out: a store-path
  # sibling of $out is not writable in a sandboxed build.
  fwStaging = "fw-assets";

  buildPhase = ''
    mkdir -p $inputsDir
    cp ${nvSource} $inputsDir/NVIDIA-kernel-module-source-610.43.03.tar.xz
    cp ${nvInstaller} $inputsDir/NVIDIA-Linux-x86_64-610.43.03-no-compat32.run

    # Run the upstream Makefile firmware target. It extracts the GSP images
    # from the installer and the Booter/boot images from the kernel source,
    # writing every family's files flat into $fwStaging.
    make INPUTS=$inputsDir ASSETS=$fwStaging firmware
  '';

  installPhase = ''
    mkdir -p $out/lib/firmware/gpu-unlock/610.43.03

    # Only the GA10x set is needed on the RTX 3060 cards (both GA104 and
    # GA106 LHR use the ga102 boot/booter assets + the single gsp_ga10x
    # image — the same set the module's recipes.h maps to them). Everything
    # else (GA100, AD102, TU102 families) is dropped.
    mv -f $fwStaging/gsp_ga10x.bin           $out/lib/firmware/gpu-unlock/610.43.03/
    mv -f $fwStaging/gsp_boot_ga102.bin      $out/lib/firmware/gpu-unlock/610.43.03/
    mv -f $fwStaging/gsp_boot_desc_ga102.bin $out/lib/firmware/gpu-unlock/610.43.03/
    mv -f $fwStaging/booter_load_ga102.bin   $out/lib/firmware/gpu-unlock/610.43.03/

    # The NVIDIA Driver License Agreement ships with the firmware package, as
    # in the upstream Arch and RPM packaging (firmware/NOTICE.md).
    mkdir -p $out/share/licenses/gpu-unlock-firmware
    install -Dm644 $fwStaging/NVIDIA-LICENSE \
      $out/share/licenses/gpu-unlock-firmware/NVIDIA-LICENSE
  '';

  meta = {
    description = "GPU-unlock firmware assets for NVIDIA Ampere/Ada GPUs";
    homepage = "https://github.com/Zagitta/gpu-unlock";
    # NVIDIA proprietary firmware, extracted unchanged from the 610.43.03
    # driver package (upstream: LicenseRef-NVIDIA).
    license = lib.licenses.unfreeRedistributable;
    platforms = lib.platforms.linux;
  };
}
