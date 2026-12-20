# GPU-unlock for server-nike (RTX 3060 GA104 + RTX 3060 LHR GA106).
#
# NixOS packaging of https://github.com/Zagitta/gpu-unlock: the out-of-tree
# kernel module unlocks the Ampere tensor-core speed selectors BEFORE the
# nvidia driver binds the card, so the driver boots the GPU already unlocked.
# The module was audited (Nov 2026): no backdoor, no host-side exploit, no
# network/exec surface; all MMIO/DMA is confined to the target GPU's BAR0.
#
# Both GPUs are Ampere sm_86 and in the module's supported-card table
# (per lspci on the machine):
#   01:00.0 NVIDIA GeForce RTX 3060 (GA104, 10de:2487)
#   02:00.0 NVIDIA GeForce RTX 3060 Lite Hash Rate (GA106, 10de:2504)
#
# HOW IT FITS TOGETHER
#
# The nvidia family loads in the initrd on this host (see
# hosts/server-nike/hardware-configuration.nix, boot.initrd.kernelModules),
# so gpu_unlock must run in the initrd ahead of it:
#
#   - boot.initrd.kernelModules carries the module into the initrd module
#     tree (makeModulesClosure resolves it from the extra/ dir of the merged
#     modules tree that boot.extraModulePackages provides).
#
#   - That option is a SET of names (type attrNamesToTrue); the evaluated
#     list is alphabetically sorted (lib.attrNames). This host's initrd is a
#     systemd initrd (its /init is the systemd binary), so
#     systemd-modules-load.service reads /etc/modules-load.d/nixos.conf —
#     rendered from exactly that sorted list (nixos/modules/system/boot/
#     systemd/initrd.nix) — and modprobes the entries one by one,
#     synchronously, in file order. "gpu_unlock" sorts before "nvidia", so
#     the unlock (module_init runs to completion before modprobe returns)
#     always finishes before the driver binds. This ordering rests on the
#     module NAME sorting before "nvidia"; a rename must keep that property.
#     (A legacy stage-1 initrd would modprobe the same sorted list from its
#     init script; the order holds either way.)
#
#   - boot.kernelModules keeps it listed for the main system as well. It is
#     a no-op after the initrd load (module already present) and re-asserts
#     the correct order should the initrd list ever change.
#
#   - Firmware: the module requests gpu-unlock/610.43.03/{gsp_ga10x,
#     gsp_boot_ga102,gsp_boot_desc_ga102,booter_load_ga102}.bin (kernel/
#     gpu_unlock/recipes.h). The firmware derivation installs exactly those
#     four; hardware.firmware puts them in the system firmware set, and
#     boot.initrd.extraFirmwarePaths forces them into the initrd (modules-
#     closure.sh also picks them up automatically from the module's
#     MODULE_FIRMWARE list — the explicit list makes the requirement
#     visible and does not depend on modinfo parsing). The initrd ships them
#     zstd-compressed; the 6.12 firmware loader decompresses on demand.
#
# SUSPEND-TO-RAM
#
# Suspend powers the card off and resets the speed selectors; the unlock is
# lost. To survive resume, two things must run, in this order:
#
#   1. gpu_unlock re-unlocks the card. It registers a PM notifier at
#      priority 1 on PM_POST_SUSPEND (main.c, pm_nb) — only when resume is
#      on and at least one card unlocked at boot.
#
#   2. nvidia resumes the driver. The module's comment in main.c states the
#      contract: "nvidia resumes its cards from its own notifier, at the
#      default priority 0, once this returns". nvidia registers that
#      notifier (priority 0, nv_pm_nb in kernel-open/nvidia/nv.c) only when
#      NVreg_UseKernelSuspendNotifiers=1 — verified against the shipped
#      proprietary 595.71.05 nvidia.ko, which carries the parameter.
#
# nixpkgs' first-class switch (hardware.nvidia.powerManagement
# .kernelSuspendNotifier) asserts open kernel modules and is therefore
# unusable on this host (proprietary modules, hardware/nvidia_ampere.nix),
# so the parameter is set via hardware.nvidia.moduleParams. Suspend is
# currently disabled on server-nike (systemd.sleep); this wiring makes it
# work if suspend is re-enabled.
#
# CAVEATS
#   • The module is unsigned; Secure Boot must stay disabled (it is).
#   • A failed unlock leaves the card's PLM gates open until power-off,
#     not reboot, and the module stays loaded (it self-references).
#   • Coherent DMA at boot is ~80 MiB per GA10x card (the GSP image),
#     freed at unlock unwind unless failure retention triggers.
#   • Suspend-to-disk (hibernate) is not covered: the power-off resets the
#     selectors, and nothing re-unlocks them after a hibernate restore.
#     Hibernation stays disabled on this host (systemd.sleep).
{ config, lib, pkgs, ... }:

let
  cfg = config.hardware.gpu-unlock;
in {
  options.hardware.gpu-unlock = {
    enable = lib.mkEnableOption "GPU-unlock kernel module for the NVIDIA Ampere tensor-core speed unlock";

    targets = lib.mkOption {
      type = lib.types.str;
      default = "all";
      description = lib.mdDoc ''
        The module's `targets` kernel parameter: "all" or a comma-separated
        list of PCI addresses (as `lspci -D` prints them). Without it the
        module loads but does nothing.
      '';
    };

    resume = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = lib.mdDoc ''
        Re-unlock the cards after resume from suspend-to-RAM (the module's
        `resume` parameter, default on). Also wires
        `NVreg_UseKernelSuspendNotifiers=1` into the nvidia module, which the
        module's resume path requires: the nvidia PM notifier (priority 0)
        resumes the driver immediately after gpu_unlock's (priority 1)
        re-unlock on PM_POST_SUSPEND.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # Extracted NVIDIA firmware: four GA10x blobs + the license agreement.
    # Lands at ${config.hardware.firmware}/lib/firmware/gpu-unlock/610.43.03/.
    hardware.firmware = [
      (pkgs.callPackage ../packages/gpu-unlock/firmware.nix { })
    ];

    # Out-of-tree driver, built against the host's actual kernel so it
    # survives a kernelPackages change (same pattern as r8712u in
    # hardware/usb-wifi.nix).
    boot.extraModulePackages = [
      (pkgs.callPackage ../packages/gpu-unlock/module.nix {
        kernel = config.boot.kernelPackages.kernel;
        kernelModuleMakeFlags = config.boot.kernelPackages.kernelModuleMakeFlags;
      })
    ];

    # Load in the initrd, before nvidia (see the header for why the order
    # holds: sorted set, "gpu_unlock" < "nvidia").
    boot.initrd.kernelModules = [ "gpu_unlock" ];

    # Main system: no-op after the initrd load, re-asserts the order if the
    # initrd list ever changes.
    boot.kernelModules = [ "gpu_unlock" ];

    # Force the four GA10x firmware files into the initrd, relative to
    # ${config.hardware.firmware}/lib/firmware. modules-closure.sh resolves
    # each against the (zstd-compressed) firmware set, so the plain .bin
    # names are correct here.
    boot.initrd.extraFirmwarePaths = [
      "gpu-unlock/610.43.03/gsp_ga10x.bin"
      "gpu-unlock/610.43.03/gsp_boot_ga102.bin"
      "gpu-unlock/610.43.03/gsp_boot_desc_ga102.bin"
      "gpu-unlock/610.43.03/booter_load_ga102.bin"
    ];

    # The command line is the opt-in: without targets the module loads and
    # returns immediately. resume is stated explicitly even though it
    # matches the module default, so the NixOS option is the single knob.
    boot.kernelParams = [
      "gpu_unlock.targets=${cfg.targets}"
      "gpu_unlock.resume=${lib.boolToString cfg.resume}"
    ];

    # Suspend-to-RAM prerequisite, see the header. The nixpkgs first-class
    # option (powerManagement.kernelSuspendNotifier) asserts open modules;
    # this host runs the proprietary ones, so set the NVreg directly.
    hardware.nvidia.moduleParams =
      lib.optionalAttrs cfg.resume {
        nvidia.NVreg_UseKernelSuspendNotifiers = 1;
      };
  };
}
