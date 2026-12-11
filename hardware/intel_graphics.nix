{ lib, pkgs, ... }:
# Read this: https://wiki.archlinux.org/title/Hardware_video_acceleration#Comparison_tables
{
  environment.systemPackages = with pkgs; [
    intel-gpu-tools # Tools for development and testing of the Intel DRM driver. (provides intel_gpu_top)
    libva-utils
    vdpauinfo
    vulkan-tools
  ];
  hardware = {
    graphics = {
      enable = true;
      enable32Bit = true;
      # mkForce is deliberate: this is the ONE Intel media stack for the iGPU
      # hosts, and it replaces the list nixos-hardware's common/gpu/intel module
      # defines for laptop-xps (intel-media-driver,
      # intel-compute-runtime-legacy1, vpl-gpu-rt) instead of concatenating with
      # it, so the fleet keeps a single Intel stack.
      #
      # The cost is real and documented here because it has bitten twice: a
      # forced definition also discards OTHER modules' entries for this option,
      # so the NVIDIA module's own additions (its userspace, the EGL external
      # platforms, nvidia-vaapi-driver) never reach /run/opengl-driver on a host
      # with a dGPU — laptop-hera and laptop-p16 are in that state today (their
      # evaluated list is the Intel five and nothing else; measured, not
      # assumed). hosts/desktop-leto re-adds them with a second forced
      # definition (list options concatenate at equal priority); any new NVIDIA
      # host must do the same, or this file must stop forcing the list — which
      # first requires deciding what laptop-xps should get from nixos-hardware.
      extraPackages = lib.mkForce (
        with pkgs;
        [
          intel-compute-runtime # OpenCL filter support (hardware tone mapping and subtitle burn-in)
          intel-media-driver # LIBVA_DRIVER_NAME=iHD — only driver needed; i965/legacy intel-vaapi-driver dropped (verified iHD works on Kaby Lake via vainfo)
          # intel-ocl # proprietary, not needed, conflicts with intel-compute-runtime, which is the modern alternative

          #(pkgs.lowPrio intel-compute-runtime-legacy1) # Tell Nix that if legacy drops in uninvited, the modern driver wins.
          libdrm # Direct Rendering Manager library and headers
          libva # Implementation for VA-API (Video Acceleration API)
          libvdpau-va-gl # VDPAU implementation using VAAPI backend
        ]
      );
      extraPackages32 = with pkgs.pkgsi686Linux; [
        intel-media-driver # LIBVA_DRIVER_NAME=iHD
        libdrm # Direct Rendering Manager library and headers
        libva # Implementation for VA-API (Video Acceleration API)
        libvdpau-va-gl # VDPAU implementation using VAAPI backend
      ];
    };
  };
  services.xserver.videoDrivers = [
    "modesetting"
    "fbdev"
  ];
  security.wrappers = {
    intel-gpu-top = {
      owner = "root";
      group = "cfo";
      capabilities = "CAP_PERFMON+pe";
      # File capabilities are not gated by the file mode: without restricting
      # the wrapper, any local user could execute it and gain CAP_PERFMON
      # (kernel perf-counter access), making the group entry decoration.
      permissions = "u+rx,g+rx,o-rx"; # 0550: root + cfo only
      source = "${pkgs.intel-gpu-tools.out}/bin/intel_gpu_top";
    };
  };
}
