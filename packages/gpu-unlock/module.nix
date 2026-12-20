# GPU-unlock kernel module: NVIDIA Ampere pre-driver tensor-core unlock.
#
# Builds the out-of-tree kernel module against the host's pinned linux_6.12
# kernel, mirroring the upstream repo's Kbuild + Makefile.  The module source
# is the gpu_unlock directory in the repo's kernel/gpu_unlock/ tree.
#
# See also: packages/gpu-unlock/firmware.nix (extracted firmware binaries)
#
# DEPENDENCIES — these host-level settings are required on Xeon E5 v4 / X99
# systems when running strata with layer-split across dual RTX 3060s. The
# chain of conditions:
#
#   1. gpu_unlock performs an FLR (Function Level Reset) in initrd to hand
#      the card off to the NVIDIA driver. The FLR forces PCIe link re-negotiation.
#      A patch in this module forces the link back to Gen 3 immediately.
#
#   2. strata-inkling (--gpus 1,0 --layer-split auto) creates a CUDA context
#      on the second GPU. The NVIDIA driver probes the link for DMA/P2P setup.
#
#   3. Xeon E5 v4 PCIe root complex does not handle the NVIDIA probe sequence
#      correctly. The link drops from Gen 3 to Gen 1 (2.5 GB/s vs ~16 GB/s).
#      Strata/Inkling decode falls to 1.1 tok/s instead of 65 tok/s.
#
# The host config must have both of these in hardware.nvidia and
# boot.kernelParams to prevent the drop. See hosts/server-nike/ for the
# full comment explaining the chain.
{
  lib,
  stdenv,
  fetchFromGitHub,
  kernel,
  kernelModuleMakeFlags,
}:

let
  modDestDir = "$out/lib/modules/${kernel.modDirVersion}/extra";
in
stdenv.mkDerivation {
  pname = "gpu-unlock-module";
  version = "2.0.0";

  # Pinned to a commit, not to a branch ref: a floating `refs/heads/main`
  # breaks the build on every upstream push (hash mismatch) instead of
  # tracking changes. Bump rev and re-run nix-prefetch-git together.
  src = fetchFromGitHub {
    owner = "Zagitta";
    repo = "gpu-unlock";
    rev = "7eb51bccae0a0b7e599e084d971170e9a1e82d0c";
    # fetchFromGitHub NAR hash of the tree at that commit.
    hash = "sha256-1KD/J1S1uyI5GGoTwQ1cU/sXeEKlG54exSvi6U+j73M=";
  };

  hardeningDisable = [ "pic" ];
  nativeBuildInputs = kernel.moduleBuildDependencies;

  # Upstream's Makefile runs exactly:
  #   make -C "$KDIR" M="$(CURDIR)" modules
  # with KDIR pointing at the kernel build tree.

  # Patch: force PCIe link speed to Gen 3 after FLR.
  # Some motherboards drop the link to Gen 1 when the FLR triggers
  # re-negotiation; NVIDIA then binds on a crippled link. Writing the
  # Gen-3 speed into PCIe_EXP_LNKCTL right after the FLR forces the
  # link back up before the driver sees the card.
  patches = [ ./pcie-gen3-fix.patch ];

  buildPhase = ''
    runHook preBuild
    make -C ${kernel.dev}/lib/modules/${kernel.modDirVersion}/build \
      M=$PWD/kernel/gpu_unlock \
      ${lib.concatStringsSep " " kernelModuleMakeFlags}
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p ${modDestDir}
    install -Dm644 kernel/gpu_unlock/gpu_unlock.ko ${modDestDir}/gpu_unlock.ko
    xz -f ${modDestDir}/gpu_unlock.ko

    runHook postInstall
  '';

  meta = {
    description = "NVIDIA Ampere pre-driver tensor-core unlock kernel module";
    homepage = "https://github.com/Zagitta/gpu-unlock";
    license = lib.licenses.gpl2Only;
    platforms = lib.platforms.linux;
  };
}
