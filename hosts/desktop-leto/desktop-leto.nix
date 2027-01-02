{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  # fancontrol config — see the "--- Fan control ---" section below.
  fanConfig = ''
    # desktop-leto — GA-B85-HD3: IT8728F (hwmon3) + coretemp (hwmon1).
    # Identified on this machine 2026-11-18: pwm1 drives the CPU_FAN header
    # (fan1, the loud one) — its hardware curve is bound to the CPU PECI
    # temperature; pwm2/pwm3 are chassis-thermistor case-fan headers.
    #
    # The zen-kernel it87 driver switches this chip to manual mode when
    # fancontrol writes 1 to pwm1_enable (kernel docs, Documentation/hwmon/
    # it87.rst: "if you want to go for manual mode just write 1 to
    # pwmN_enable"); fancontrol 3.6.2 does exactly that. Writing 0 instead
    # means "on/off" mode, where the duty register is locked (EBUSY).
    #
    # Curve (i7-4771, 84 W, stock cooler): near-silent below 45 C (the fan's
    # practical minimum is ~974 RPM even at 0 % duty), full speed at 75 C —
    # well below the 100 C throttle point.
    INTERVAL=10
    DEVPATH=hwmon1=devices/platform/coretemp.0 hwmon3=devices/platform/it87.2608
    DEVNAME=hwmon1=coretemp hwmon3=it8728
    FCTEMPS=hwmon3/device/pwm1=hwmon1/temp1_input
    FCFANS=hwmon3/device/pwm1=hwmon3/device/fan1_input
    MINTEMP=hwmon3/device/pwm1=45
    MAXTEMP=hwmon3/device/pwm1=75
    MINSTART=hwmon3/device/pwm1=60
    MINSTOP=hwmon3/device/pwm1=15
    MINPWM=hwmon3/device/pwm1=0
    MAXPWM=hwmon3/device/pwm1=255
  '';

  # The host's NVIDIA Vulkan ICD, resolved by the graphics tmpfiles rule at
  # boot so it survives driver upgrades - see the "Vulkan ICD for the Steam
  # container" note below. Two files because the loader cannot load a 64-bit
  # ICD in a 32-bit process: 32-bit Proton/Wine games (and Lutris's wine) use
  # their own loader, which reads the same variable. Each width ignores the
  # other's json.
  nvidiaIcd = "/run/opengl-driver/share/vulkan/icd.d/nvidia_icd.json";
  nvidiaIcd32 = "/run/opengl-driver-32/share/vulkan/icd.d/nvidia_icd.json";

  # puts Steam (and every game it starts) in the transient user scope
  # steam-gaming.scope (packages/steam-scoped). This host also sets the Vulkan
  # ICD in Steam's environment, so it wraps its own steam.override.
  steamScoped = import ../../packages/steam-scoped { inherit pkgs; };
in
{
  imports = [
    # Include the results of the hardware scan (generated on real hardware).
    ./hardware-configuration.nix

    # The spare data HDD (/dev/sda1, LUKS2 + btrfs) and its /data mount.
    # Declared outside the generated file so a nixos-generate-config re-run
    # cannot drop it.
    ./data-volume.nix

    # Shared family-laptop module set (IVP; desktops get the same apps, games,
    # desktop stack, and security policies).
    ../../environments/family-laptop.nix

    # Pinned age host identity (services/host-age.nix): the keypair in
    # ssh-keys/hosts/desktop-leto is pinned as the /etc/ssh host key (private key installed per
    # secrets-structure/README.md) and audited against secrets.nix at build time.
    ../../services/host-age.nix
    {
      services.hostAge = {
        enable = true;
        pubKey = ../../ssh-keys/hosts/desktop-leto.pub;
      };
    }

    # Desktop-specific stacks (Plasma + Wine for Windows games/compatibility).
    ../../desktop/plasma.nix
    ../../apps/wine.nix

    # commonHm.hostName: home-manager modules cannot reach
    # config.networking.hostName, so the host name is passed explicitly.
    {
      home-manager.users.aeiuno = {
        imports = [ ../../users/aeiuno/aeiuno-hm.nix ];
        commonHm.hostName = "desktop-leto";
      };
    }
    {
      home-manager.users.nicky = {
        imports = [ ../../users/nicky/nicky-hm.nix ];
        commonHm.hostName = "desktop-leto";
      };
    }
    {
      home-manager.users.sven = {
        imports = [ ../../users/sven/sven-hm.nix ];
        commonHm.hostName = "desktop-leto";
      };
    }
    {
      home-manager.users.aaron = {
        imports = [ ../../users/aaron/aaron-hm.nix ];
        commonHm.hostName = "desktop-leto";
      };
    }
    # Unsloth Studio is enabled for nicky on every family host
    # (users/nicky/nicky-hm.nix). desktop-leto runs the native backend with
    # Unsloth Desktop instead of the container: inference lives on server-nike
    # and laptop-p16, and Desktop talks to the LiteLLM proxy for models.
  ];

  # In this file comes everything that is specific to this host.
  networking.hostName = "desktop-leto"; # Define your hostname.

  # Syncthing device name for this host (see services/syncthing/pool.nix).
  services.syncthing.self = "desktop-leto";

  # --- Optical Drive ---
  # HL-DT-ST DVDRAM GH24NSB0 · SATA DVD±RW · 24× CD-R / 16× DVD-R
  # /dev/sr0 · kernel module: sr_mod (already in boot.initrd.availableKernelModules)
  # EOL: DVD±RW drives are legacy; useful for occasional media install,
  #       game disc backups, or reading older physical media.
  #

  # --- Motherboard ---
  # Gigabyte GA-B85-HD3 · Socket 1150 · Intel B85 · first sold Q2 2013 (Jun)
  # --------------------------------------------------------
  # CPU   │ Intel Core i7-4771 (Haswell, Q3 2013) — 4C/8T, 3.5 GHz
  #       │ Base 3.5 / Turbo 3.9, AVX2, 8 MB L3, HD Graphics 4600
  #       │ EOL: peak of socket 1150; no CPU upgrade path
  # RAM   │ 2×8 GB TimTec DDR3 1600 MHz CL11-11-11-28, 1.5 V
  #       │ (standard DDR3, confirmed not DDR3L 1.35 V)
  #       │ 2Rx8 (dual-rank, x8 chip density)
  #       │ Part #: 75TT16NU2R8GRN-8G · Batch: PR260817ED#NP15
  #       │ Installed in slots 1 & 2 only — slots 3 & 4 are dead;
  #       │ no configuration (1×8, 2×8, 3×8, 4×8) POSTs with DIMMs
  #       │ in slots 3/4. 4×8GB (all slots) also does not POST.
  #       │ B85 chipset hard cap: 4× DIMM, 8 GB per slot, 32 GB
  #       │ total. 2×16 GB DIMMs do not POST (confirmed). No
  #       │ upgrade path within this platform; a new motherboard
  #       │ + DDR5 is required for 64 GB+. No ECC, no RDIMM.
  #       │ LLM work: ~5 GB models at 4-bit quantized fit with
  #       │ ~10 GB for context + headroom, but generation is slow
  #       │ on CPU.
  # PCIe  │ 1× PCIe 3.0 x16 (full), 1× PCIe 3.0 x16-phys/x4-electrical
  #       │ 2× PCIe 2.0 x1 — no SLI, no CXL, no native NVMe
  # SATA  │ 6× SATA III (6 Gbps) — no M.2 slot
  # BIOS  │ Basic UEFI (GOP), CGA legacy — boots the NixOS systemd-boot
  #       │ entry (see the --- Bootloader --- section below)
  # LAN   │ Realtek RTL8111G · Audio: Realtek ALC887
  # WiFi  │ Mercusys MA37BE(UN) · BE6500 tri-band Wi-Fi 7 (802.11be)
  #       │ 2882 + 2882 + 688 Mbps + Bluetooth 5.4
  #       │ P/N 0852500047 · S/N 225B608001319
  #       │ MediaTek MT7925 (Filogic 360, 14c3:7925) PCI-E ×1 card,
  #       │ mt7925e driver, ~4 W draw — negligible on the +12 V rail.
  #       │ EOL: BIOS updates ceased ~2018, platform is dead
  #
  # --- Upgrades (4 paths) ---
  # 1. USB 3.2 Gen 2 (10 Gbps) PCIe x1 card with USB-C — targeted at
  #       an HP G5 docking station: the card's USB-C output feeds the
  #       dock's USB-C upstream; a USB-C selector switch sits between
  #       card and dock so mouse + keyboard (and any other docked
  #       peripherals) toggle between desktop-leto and the laptop.
  #       Gen 2 is the fastest standard that makes sense here —
  #       Gen 2x2 (20 Gbps) is overkill on a PCIe 3.0 x1 slot and
  #       cheap cards are unreliable. Choose an ASMedia ASM2142 or
  #       ASM1142 controller (good Linux xhci-pci support, avoid
  #       Fresco Logic which can be finicky on older kernels).
  # 2. GPU — NVIDIA GeForce RTX 3050 6GB (GA107, Ampere, 70 W, no external
  #       power) installed, driven by the open 620 modules as the primary GPU.
  #       It replaced a GT 730, whose 470 branch had neither GBM nor KMS. 6 GB
  #       of VRAM is the ceiling for local LLM work here; the RAM note below
  #       still applies.
  # 3. CPU — upgrade i7-4771 (3.5 GHz base / 3.9 GHz turbo) to a
  #       4.0 GHz+ Haswell part (e.g. i7-4960X 3.6/4.0 GHz or
  #       i7-4771 itself at 3.5/3.9 — the 4771 already has the
  #       highest stock turbo for a locked B85 build). Overclocking
  #       is impossible on the B85 (non-Z chipset). Limited gain on
  #       a platform this old.
  # 4. CXL/PCIe-to-DDR4 extension card — experimental. A CXL 2.0
  #       expansion card (e.g. Marvell-based) lets a PCIe 3.0 x16
  #       host attach 8× DDR4 UDIMMs as memory expansion. Feasible
  #       on this board's x16 slot; latency is higher than native,
  #       and the DDR4 dies must be compatible with the CXL memory
  #       controller. See:
  #       https://videocardz.com/newz/new-cxl-2-0-card-lets-ddr5-servers-reuse-eight-ddr4-memory-modules
  #       Would let repurpose the 32 GB DDR3 into a new DDR4/DDR5
  #       system and squeeze an extra 64 GB (or more) out of this
  #       board as temporary LLM RAM. Untested on consumer B85 —
  #       these cards target Xeon/E5 server platforms.

  # --- GPU / Display ---
  # NVIDIA GeForce RTX 3050 6GB (GA107, Ampere, 70 W, slot-powered) is the
  # primary/display GPU; the Intel HD 4600 iGPU (i915) stays as a second DRM
  # device for VA-API only. The card replaced a GT 730 (Kepler), so Kepler's
  # last branch (proprietary 470) and the linux_6_12 pin it forced are both
  # gone — see the kernel note below.
  #
  # "nvidia" is the ONLY X driver, and that is what makes the NVIDIA Screen
  # screen 0. Two facts, checked against the pinned sources rather than assumed:
  #   - services.xserver.videoDrivers only turns names it knows into X drivers;
  #     unknown ones are dropped there on purpose because another module may
  #     resolve them (nixos/modules/services/x11/xserver.nix:852-867). "nvidia"
  #     is one of those: the NVIDIA module appends its own Device/Screen
  #     (nixos/modules/hardware/video/nvidia.nix:643 sets
  #     `display = !offloadCfg.enable`, so it is a display device).
  #   - List options concatenate. Listing "modesetting"/"fbdev" as well (as this
  #     host did while the monitor hung off the iGPU) puts their Screens first
  #     and the NVIDIA Screen after them. X has exactly one screen 0 and cannot
  #     pick the GPU that has the monitor, so with the monitor on the RTX 3050
  #     that order would leave screen 0 blank.
  # mkForce: hardware/intel_graphics.nix defines ["modesetting" "fbdev"] and
  # list definitions concatenate; mkForce replaces that with this single entry.
  services.xserver.videoDrivers = lib.mkForce [ "nvidia" ];

  # One rule: kernel and driver come from ONE nixpkgs evaluation. Here that is
  # the unstable pin's linux_zen set (flake.nix, desktop-leto). It is not a
  # preference: the newest driver in the stable pin (595.71.05) does not compile
  # against that pin's zen (7.3.4) — the module build dies in kernel-open
  # ("Makefile:59: modules Error 2") — while the unstable set pairs zen 7.3.6
  # with 620.73.04, built against it. That is what retired the old linux_6_12
  # pin, which existed only because 470.256.02 carries distribution patches up
  # to Linux 7.0.
  nixpkgs.config.nvidia.acceptLicense = true;

  hardware.graphics.enable = true;

  # hardware/intel_graphics.nix force-sets the 64-bit list to the Intel media
  # stack, and a forced definition discards the NVIDIA module's own entries. A
  # second forced definition concatenates with the first (list options merge by
  # concatenation at equal priority) and restores exactly what the NVIDIA module
  # contributes here: the driver's userspace, the EGL external platforms it
  # selects by version — egl-wayland, egl-gbm from 495, plus egl-wayland2 and
  # egl-x11 from 560 (nvidia.nix:470-482) — and nvidia-vaapi-driver, which
  # videoAcceleration turns on by default (:705). The 32-bit list is not forced
  # in that file, so lib32 arrives on its own.
  hardware.graphics.extraPackages = lib.mkForce [
    config.hardware.nvidia.package.out
    pkgs.egl-wayland
    pkgs.egl-gbm
    pkgs.egl-wayland2
    pkgs.egl-x11
    pkgs.nvidia-vaapi-driver
  ];

  hardware.nvidia = {
    # Same shape as laptop-p16's block (hosts/laptop-p16/hardware-configuration.nix),
    # with one difference: the driver is selected by `branch` rather than by
    # `package`, because the kernel — and with it the nvidiaPackages set —
    # comes from the unstable pin. `branch` resolves against
    # config.boot.kernelPackages.nvidiaPackages
    # (nixos/modules/hardware/video/nvidia.nix:13, :301-340), so the driver
    # cannot drift away from the kernel it is built for.
    branch = "production";

    # Open kernel modules: GA107 is Turing-class or newer, where nixpkgs calls
    # them the suggested choice (nvidia.nix:419-420) and NVIDIA is retiring the
    # proprietary ones. The userspace driver is still NVIDIA's proprietary blob
    # — nothing here selects nouveau.
    open = true;

    # Desktop card: no dynamic boost (a laptop power-balancing mechanism).
    dynamicBoost.enable = false;
    gsp.enable = true; # GPU System Processor; required by the open modules.

    # Required: gives the DRM/GBM device a Wayland compositor needs and, from
    # 545 on, the driver's own framebuffer console (nvidia.nix:801-805).
    modesetting.enable = true;

    # Enable the Nvidia settings menu, accessible via `nvidia-settings`.
    nvidiaSettings = true;

    # Never sleep the GPU. This host refuses suspend outright
    # (systemd.sleep.settings.Sleep.AllowSuspend = false below), so there is no
    # resume path for PreserveVideoMemoryAllocations to serve either.
    powerManagement = {
      enable = false;
      finegrained = false;
    };

    videoAcceleration = true; # nvidia-vaapi-driver: VA-API over NVDEC.

    # No prime block, unlike laptop-p16: that exists for Optimus laptops which
    # render on the dGPU but must output through the iGPU. Here the monitor is
    # plugged into the RTX 3050, so the iGPU is only a VA-API device.
  };

  # --- Vulkan ICD for the Steam container, SCOPED TO STEAM ---
  # The Steam client and every Proton game run inside Valve's pressure-vessel
  # container (~/.local/share/Steam/steamapps/common/SteamLinuxRuntime_4, steamrt4
  # - the runtime in use here; ~/.local/share/Steam/steamrt64/pv-runtime/steamrt3c
  # exists on disk too). On this host the ICDs live in
  # /run/opengl-driver/share/vulkan/icd.d - a tmpfiles symlink
  # (nixos/modules/hardware/graphics.nix:133-141) that the host loader finds
  # because nixpkgs makes it the loader's SYSCONFDIR
  # (pkgs/by-name/vu/vulkan-loader/package.nix:53). The pinned Mesa (26.1.8)
  # does ship an NVK ICD - nouveau_icd.x86_64.json is in that directory - but
  # NVK cannot bind the device while the proprietary 620 driver owns it, so the
  # RTX is invisible to the loader unless its own ICD is named explicitly.
  # Measured 2026-12-11 with one client, minutes apart:
  #   unset -> gpus { id 1 "Intel(R) HD Graphics 4600", MesaIntel },
  #            default_gpu_id 1 - every Proton game crashed on that 1.6 GiB
  #            device (Lode Runner Legacy died at launch);
  #   set   -> gpus { id 1 "NVIDIA GeForce RTX 3050", 6.7 GB,
  #            k_EGpuDriverId_NvidiaProprietary }, default_gpu_id 1 - the same
  #            game runs.
  # Both widths are named because a 32-bit loader cannot load the 64-bit ICD,
  # and both variable names because VK_ICD_FILENAMES is the deprecated alias
  # that older launch options still set. The container's loader is not the
  # reason: steamrt4 ships libvulkan 1.4.309 (measured), and VK_DRIVER_FILES has
  # existed since 1.3.204.
  #
  # The scope is Steam, not the session. This was environment.sessionVariables
  # until 2026-12-12, and that was the bug: it hid the Intel iGPU from EVERY
  # Vulkan client in the session, Steam's container included but not alone.
  # Plasma's About page (kcms/about-distro in kinfocenter 6.6.6) does not pair
  # devices: it compares the DRM GPU count with the Vulkan list after dropping
  # entries named llvmpipe, and on a mismatch it discards the Vulkan list and
  # resolves every row through the OpenGL helper with __NV_PRIME_RENDER_OFFLOAD,
  # which is why both read NVIDIA. Journal: "GPU count mismatch (from vulkan).
  # Missing vulkan drivers or no hardware support? 1 2". Measured 2026-12-12,
  # kinfocenter-vulkan-helper: with the variables -> [{RTX 3050, type 2}];
  # without -> {RTX 3050, type 2}, {Intel HD Graphics 4600 (HSW GT2), type 1},
  # {llvmpipe, type 4}, and kinfocenter then logs no mismatch.
  # The container does not need the session-wide form either: pressure-vessel
  # builds its own ICD list under /usr/lib/pressure-vessel/overrides from
  # /run/host, and nvidia_icd.json is in the list it generates on this host.
  # programs.steam.package's extraEnv is the documented hook for exactly this -
  # see the option's own example (nixos/modules/programs/steam.nix:41-89) - and
  # pkgs/by-name/st/steam/package.nix:121-123 exports it with `set -a` inside
  # the FHS env, so Steam and every child it launches inherit it. `apply` there
  # merges this with the module's own extraEnv rather than dropping either
  # (steam.nix:58-67).
  #
  # VK_LOADER_DRIVERS_SELECT, and the real cause. The Steam process here starts
  # with VK_LOADER_DRIVERS_SELECT=*intel* and DRI_PRIME=pci-0000_00_02_0 in its
  # environment (measured in the environment of the steam FHS wrapper under
  # /proc). That pair is switcheroo-control's environment string for the
  # INTEGRATED device. This repo enables switcheroo-control (games/games.nix:49),
  # and `switcherooctl list` reports, measured 2026-12-12:
  #   Device 0  RTX 3050 -> __GLX_VENDOR_LIBRARY_NAME=nvidia
  #                         __NV_PRIME_RENDER_OFFLOAD=1
  #                         __VK_LAYER_NV_optimus=NVIDIA_only
  #                         VK_LOADER_DRIVERS_SELECT=*nvidia*
  #   Device 1  iGPU     -> DRI_PRIME=pci-0000_00_02_0
  #                         VK_LOADER_DRIVERS_SELECT=*intel*
  # So Steam is launched down the integrated path even though its desktop entry
  # asks for the discrete one (steam.desktop: PrefersNonDefaultGPU=true,
  # X-KDE-RunOnDiscreteGpu=true). Next to the single-vendor ICD above that filter
  # is fatal: the loader only loads manifests whose FILE NAME matches the
  # pattern, "intel" matches none of them, and Vulkan ends up with no driver.
  # Measured 2026-12-12, same container, same game:
  #   *intel*  + the NVIDIA ICD -> "vkCreateInstance: Found no drivers!" /
  #     ERROR_INCOMPATIBLE_DRIVER; AoE2 DE died at launch, before any window;
  #   *nvidia* + the NVIDIA ICD -> the RTX enumerates and the game reaches its
  #     own window.
  # This pin is a default, not a lock: it wins against the inherited environment,
  # but a per-game launch option - or a launcher that sets the variable itself,
  # e.g. `switcherooctl launch` - is applied afterwards and wins over it. The
  # cause is switcheroo-control handing Steam the iGPU, and this host has no iGPU
  # display path to offload to (services.xserver.videoDrivers = [ "nvidia" ],
  # no prime block), so disabling switcherooControl here would remove the cause
  # and let this pin go.
  #
  # DRI_PRIME is deliberately left alone: measured 2026-12-12 it is inert on this
  # host's GLX/NVIDIA path - glxinfo reports the RTX with it set, empty or unset
  # - so overriding it would be an unmeasured change to a variable that is not
  # hurting.
  # Lutris does not inherit any of this: it runs Wine on the host, where Vulkan
  # offers the RTX, the iGPU and llvmpipe (vulkaninfo --summary, measured). It is
  # exposed to the same switcheroo environment if launched down the iGPU path.
  programs.steam.package = steamScoped (
    pkgs.steam.override {
      extraEnv = {
        VK_ICD_FILENAMES = "${nvidiaIcd}:${nvidiaIcd32}";
        VK_DRIVER_FILES = "${nvidiaIcd}:${nvidiaIcd32}";
        VK_LOADER_DRIVERS_SELECT = "*nvidia*";
      };
    }
  );

  # No MANGOHUD=1 in the Steam environment: it drew the FPS overlay over every
  # game launched on this host, and the overlay is only wanted while measuring.
  # MangoHud stays installed (games/games.nix), so it is opt-in per game with
  # the launch option `mangohud %command%`. No DRI_PRIME is set here: the RTX is
  # the only GPU wired to the display, so offload has nothing useful to select -
  # although switcheroo-control still injects DRI_PRIME for the iGPU (see above).
  # programs.steam.package is overridden to scope the Vulkan ICD to the Steam
  # container (see the block above) and to wrap Steam in the user scope
  # (packages/steam-scoped); every other option stays the module default.

  # --- Session type: X11 greeter, X11 Plasma by default, Wayland offered ---
  # Both renderers work on the 620 open modules (GBM + KMS), so neither
  # override is a driver constraint any more — they keep this host's status quo.
  # sddm.wayland.enable does not merely pick a renderer: it writes
  # DisplayServer=wayland (nixos/modules/services/display-managers/sddm.nix:67),
  # i.e. the greeter itself becomes a kwin_wayland client; plasma6.nix
  # mkDefaults it to true. Drop this line and the defaultSession line below to
  # take the fleet's Wayland defaults instead.
  services.displayManager.sddm.wayland.enable = lib.mkForce false;

  # desktop/xserver.nix sets defaultSession = "plasma" (the Wayland session);
  # this host keeps logging in to "plasmax11", so the name takes mkForce. The
  # Wayland session stays in the pool and can still be picked per login.
  services.displayManager.defaultSession = lib.mkForce "plasmax11";

  # The session pool is deliberately left as plasma6.nix defines it
  # (nixos/modules/services/desktop-managers/plasma6.nix:307): one
  # kdePackages.plasma-workspace.sessions output carrying BOTH
  # share/xsessions/plasmax11.desktop and share/wayland-sessions/plasma.desktop.
  # SDDM lists each tree by its own SessionDir key (sddm.nix:92 Wayland, :102
  # X11), so both entries appear; the pool builder verifies every declared name
  # against those files
  # (nixos/modules/services/display-managers/default.nix:21-30).
  #
  # This host used to force an X11-only pool (mkForce plus a synthetic
  # runCommandLocal carrying just share/xsessions, with an assertion that
  # "plasma" could never be provided). That existed for the GT 730, where
  # Wayland could not start at all. Both the narrowing and the assertion are
  # gone: the RTX 3050 on the 620 modules provides the GBM/KMS path a Wayland
  # session needs.
  #
  # Endgame, so the next reader does not have to rediscover it: Plasma 6.8
  # (2026-10-14) has no X11 session, 6.7 is the last release that ships one, and
  # KDE supports the 6.6 LTS X11 session into early 2029
  # (community.kde.org/Plasma/Wayland_Known_Significant_Issues). This pin is
  # Plasma 6.6.6, so both sessions are fine here. When the pin moves past 6.7,
  # "plasmax11" and the greeter override disappear from nixpkgs, and this host
  # logs in to Wayland like the rest of the fleet.

  # Greeter theme: this host does not pick one. plasma6.nix sets "breeze", which
  # declares QtVersion=6 and loads with the Qt6 greeter this package ships; with
  # kid accounts present services/malcontent.nix overrides it to "breeze-kids"
  # (a copy of Breeze plus the parental-control login notice). Either way, do not
  # set services.displayManager.sddm.theme to a legacy bundled theme (maldives,
  # elarun, maya): those omit QtVersion, so SDDM 0.21 asks for an unversioned
  # `sddm-greeter` that does not exist and silently falls back to the built-in
  # theme — the greeter then looks unthemed (journal: "requires missing
  # .../bin/sddm-greeter. Using fallback theme").

  # kmscon would work now the RTX 3050 provides both KMS and GL, so this is a
  # console preference and no longer the driver constraint it used to be: plain
  # getty keeps tty2-tty6 usable before and after X (SDDM owns tty1) and leaves
  # the GPU to the session instead of holding a GL context for a console that is
  # rarely used. Revisit by dropping this line and letting desktop/console.nix
  # apply (hwRender = true).
  services.kmscon.enable = lib.mkForce false;

  # No display mode is forced. The monitor is the Samsung S27E500 (1920x1080,
  # 60 Hz) plugged into the RTX 3050, and the nvidia driver inherits the panel's
  # preferred mode over EDID, so the greeter and the session run at 1920x1080.
  #
  # What was here before, and why it is gone: the greeter's X setup forced
  # `xrandr --output DP-1 --mode 2560x1440 --rate 120`, written when the AOC
  # (2560x1440) hung off the GT 730 and flickered at 60 Hz. The `--rate 120`
  # did not fail as the trailing `|| true` assumed — xrandr resolves a named
  # mode first and then picks the *nearest* refresh rate (find_mode_for_output
  # in xrandr.c), so with no 120 Hz mode it silently applied the panel's 60 Hz
  # mode and left the greeter at 2/3 of the panel, dimmed behind the monitor's
  # "best mode is 4K 60 Hz" notice. Forcing a mode here can only under-drive a
  # panel; if a specific refresh is ever needed, put it in the per-user KScreen
  # config (System Settings → Display), which survives this.

  # --- Fan control ---
  # The stock Intel cooler on the i7-4771 is the loudest part of the box.
  # fancontrol (lm_sensors, installed in roles/system.nix) drives pwm1 — the
  # CPU_FAN header on the IT8728F Super I/O chip — from the coretemp curve
  # in `fanConfig` above. The chip leaves its BIOS auto curve and follows the
  # software one; the CPU runs a few degrees warmer but stays far below the
  # 100 °C throttle point, so there is no performance cost — only less noise.
  #
  # The `it87` module is loaded at boot so the hwmon interface exists for
  # fancontrol (and `sensors`). If the module or the fancontrol service is
  # ever missing, the chip simply stays on its BIOS auto curve — safe by
  # default, just louder.
  #
  # Tune: adjust MINTEMP/MAXTEMP/MINSTART/MINSTOP in fanConfig, then
  # `sudo nixos-rebuild switch`. Check state with `sensors` (fan1 = CPU fan)
  # and `systemctl status fancontrol`.
  hardware.fancontrol.config = fanConfig;
  hardware.fancontrol.enable = fanConfig != "";

  # Super I/O chip driver (fan headers + hwmon readings for this board).
  boot.kernelModules = [ "it87" ];

  # --- Bootloader ---
  # UEFI boot via systemd-boot (matches the running system).
  # Keep 5 generations max to prevent EFI partition fill-up.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.systemd-boot.configurationLimit = 5;

  # The console, and with it the LUKS passphrase prompt, is drawn from the
  # initrd's firmware framebuffer — boot.initrd.kernelModules carries no NVIDIA
  # module, so nothing in this file can move it. With the monitor on the RTX
  # 3050, the board's initial display output must be the add-in slot (PEG). If
  # it is left on the iGPU, the prompt is invisible while the cable is on the
  # 3050: typing the passphrase still boots, and SDDM appears once nvidia-drm
  # loads. BIOS setting, not expressible here.

  # --- PSU ---
  # CoolerMaster RS460-PSAP-I3 · 460 W peak / 400 W continuous · +12 V rail
  # 300 W (25 A). Peak system draw: i7-4771 (84 W) + RTX 3050 (70 W) +
  # rest (~50 W) ≈ 204 W on the +12 V rail — the 400 W continuous rating
  # has ample headroom, and even an ~250 W 8 GB card would still fit.
  # The real bottleneck for LLM work is the RAM: 16 GB is the practical
  # cap here (slots 3/4 dead, see above). 7B models at 4-bit quantized
  # (≈4–5 GB) fit with comfortable context headroom, but generation is
  # slow on the i7-4771. Beyond 16 GB requires a full platform
  # replacement (motherboard + DDR5).

  # --- Boot / Power ---
  # This host imports environments/laptop.nix (via family-laptop.nix), so it
  # also gets that file's laptop policies: thermald, power-profiles-daemon,
  # zram (mkDefault 50% of RAM) and upower. They are not harmful here and zram
  # is genuinely useful on a 16 GB box with no second drive, so they are left
  # on rather than un-pinned per host. upower finds no battery and idles.
  # What matters here is keeping the machine out of the sleep states that upset
  # the Wi-Fi card, so the idle policies below stay deliberately simple.
  services.logind.settings = {
    Login.HandleLidSwitch = "ignore";
    Login.HandleLidSwitchExternalPower = "ignore";
  };

  # --- GPU power management ---
  # The RX 570 (Ellesmere, GCN 1.5) hangs on runtime PM transitions: every ~1 s
  # the kernel logs `ring sdma0 timeout` followed by `GPU Recovery Failed: -19`.
  # This is a known issue with open-source amdgpu on RX 400/500 series.
  # Disabling runtime PM (`runpm=0`) stops the hangs with negligible power
  # impact on a desktop (the card stays at idle power ~15 W instead of ~10 W).
  boot.kernelParams = [ "amdgpu.runpm=0" ];

  # Both Wi-Fi radios here are MediaTek MT7925: the PCIe one is mt7925e
  # (now wlp3s0 — it was wlp1s0 until the GPU swap renumbered the PCI
  # devices; that is exactly why nothing here matches on the interface name)
  # and the USB dongle is mt7925u (wlp0s20u12). Stock mt76 ships
  # 802.11 power save enabled and handles PS badly: AP-side inactivity
  # disconnects (reason=4), latency spikes, and a scan engine that wedges
  # ("Reject scan trigger since one is already pending") until the interface
  # is reset (Ubuntu #2170180, openwrt/mt76 #1108). Disable 802.11 PS on every
  # radio; system suspend stays refused below, so there is no resume path left.
  #
  # NMSettingWirelessPowersave values (nm-settings-nmcli): default=0, ignore=1,
  # disable=2, enable=3. nixos/modules/services/networking/networkmanager.nix:692
  # maps false -> 2 and true -> 3, so the NixOS boolean is already correct.
  # Do NOT add settings.connection."wifi.powersave": value 1 is "ignore", it
  # wins over the option, and it leaves the driver default (on) in place.
  networking.networkmanager.wifi.powersave = false;

  # Belt and braces for the interval before NetworkManager activates a profile.
  # Match the driver, not the interface name: predictable naming makes these
  # wlp3s0 / wlp0s20u12 (the PCIe index follows the slot, so a hardware change
  # renames it — it read wlp1s0 until the GPU went in), so the former
  # KERNEL=="wlan*" rule never fired and both radios kept power save on. The
  # USB Wi-Fi dongle needs its own rule —
  # it has no PCI vendor/device attributes to match on.
  # Bluetooth part is combined below with the USB autosuspend rule.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="net", ENV{ID_NET_DRIVER}=="mt7925e", RUN+="${pkgs.iw}/bin/iw dev %k set power_save off"
    ACTION=="add", SUBSYSTEM=="net", ENV{ID_NET_DRIVER}=="mt7925u", RUN+="${pkgs.iw}/bin/iw dev %k set power_save off"
    ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="13d3", ATTR{idProduct}=="3631", ATTR{power/control}="on"
  '';

  # --- Suspend ---
  # The MT7925 (mt7925e) loses its firmware state over suspend-to-RAM on this
  # board: every resume logs `pci_pm_resume returns -110`, mac80211 reports
  # "Hardware became unavailable upon resume", the driver falls back to a full
  # chip reset + firmware reload and wpa_supplicant re-associates ~15 s later
  # (kernel bugzilla #220395; fix c182bfe944eb only lands in 7.4+/7.3.y).
  # A desktop does not need S3, so refuse the sleep verbs rather than paying a
  # Wi-Fi outage per suspend. Screen blanking/DPMS is unaffected.
  systemd.sleep.settings.Sleep = {
    AllowSuspend = false;
    AllowHibernation = false;
    AllowSuspendThenHibernate = false;
    AllowHybridSleep = false;
  };

  # --- Networking ---
  # DNS: same Tailscale-first resolver as the laptops.
  networking.networkmanager.insertNameservers = [
    "100.100.100.100"
    "1.1.1.3"
    "1.0.0.3"
  ];

  # Keep the card out of PCIe ASPM as well. This board currently disables ASPM
  # on every link (LnkCtl: ASPM Disabled), so this is insurance: a BIOS reset or
  # a kernel default change would otherwise re-expose the L1.2 bug where pings
  # to the AP spike to 0.4-2 s and TX retries sit at 30-50 % (Ubuntu #2170180).
  # Scoped to mt7925e so the GPU/SATA links keep whatever the firmware allows.
  boot.extraModprobeConfig = ''
    options mt7925e disable_aspm=1
  '';

  # The Bluetooth half of the MT7925 is a USB function of the same combo module
  # (13d3:3631). It currently sits in USB autosuspend (power/control=auto, 2 s),
  # which is exactly the kind of sleep state worth refusing on a desktop that
  # keeps its keyboard/mouse/gamepad bonded all day. hardware/bluetooth.nix only
  # pins Intel 8087 controllers, so the MediaTek part is covered here.
  # (Combined with the Wi-Fi power save rule above in a single udev.extraRules.)

  # Kernel stance for this card. The rule, not a snapshot - re-check it after
  # every `nix flake update`, because linux_zen follows nixpkgs on its own:
  #
  #   * 7.3.0 and 7.3.1 are UNSAFE. c4edf9e3e0e5 (merged in v7.3-rc1) sets the
  #     WM2 rx mask for a queue that has no NAPI, so mt7925e_mac_reset()
  #     NULL-derefs in napi_disable() and freezes the box. A reset happens on
  #     firmware errors and RX hangs too, not just on suspend, so the S3 refusal
  #     above does not cover this one.
  #     => acceptable: <= 7.2.x (predates the regression) or >= 7.3.2.
  #   * 7.3.2+ carries the fix c182bfe944eb. It does not fix resume: Yi Cong's
  #     "do not report resume failure after reset recovery" is not upstream yet,
  #     which is why S3 stays refused above. Irrelevant while S0ix/S3 are off.
  #   * Firmware comes from linux-firmware (20261019 at the time of writing) and
  #     the card loads the current MT7925 patch image, so a kernel switch does not
  #     change it; nothing to pin there.
  #
  # The kernel now comes from the GPU section above: the unstable pin's zen,
  # currently 7.3.6, paired with the 620 driver. That is above the 7.3.2 fix
  # (c182bfe944eb), so the rule holds; a future pin that lands on 7.3.0 or 7.3.1
  # is still a stop. The hardening below (powersave off, no ASPM, BT out of
  # autosuspend, sleep verbs refused) is version-independent. Check the version
  # with:
  #   nix eval --raw .#nixosConfigurations.desktop-leto.config.boot.kernelPackages.kernel.version

  # --- Nix ---
  # 16 GB RAM -> 2 parallel builds leaves headroom for the desktop and
  # local LLM work alongside compilation.
  roles.nix.maxJobs = 2;

  # --- Nix-serve firewall (LAN access) ---
  # laptop-firewall.nix (imported via family-laptop.nix) only allows port 5000
  # from Tailscale. desktop-leto also serves on the local LAN.
  networking.firewall.extraInputRules = ''
    tcp dport 5000 ip saddr 192.168.178.0/24 accept # nix-serve LAN
  '';

  # Lingering for nicky's user manager: it keeps the user manager (and the units
  # installed by home-manager) running with no login session. The units
  # installed for nicky here are agenix.service, flatpak-install.service,
  # nestor-mount.service (the rclone mount of the NAS over Tailscale) plus the
  # graphrag-watch and nix-gc timers; Unsloth Desktop has no service and starts
  # its backend on launch. Every host sets it.
  users.users.nicky.linger = true;
  # aeiuno's opencode background service (users/opencode-serve.nix) must run
  # without a login, on every host — same linger mechanic.
  users.users.aeiuno.linger = true;

  # --- Syncthing ---
  # The shared pool.nix (services/syncthing/pool.nix) is the single source of
  # truth: desktop-leto (2 TB disk) syncs all folders in the pool — exact same
  # access config as the laptops. The module derives the folder set from the
  # pool via selectFoldersForHost, so nothing is declared here.

  # --- Backup host (planned, 2026-12-14) ---
  # A third SATA disk (CMR; sizing in the plan — /sync alone is 1.2 TiB) is to
  # hold restic repositories at /backup: set A backs up this host's full pool
  # replica from the local /sync (a plain directory on the root filesystem,
  # not a mount), set B the host's own homes and configuration, set C the
  # photos and music on nestor that live outside the Syncthing pool, pulled
  # over SMB from the LAN (videos out of scope — re-rippable via the planned
  # digitization station; mount pattern: the inactive
  # services/cifs-nestor.nix, ordered via RequiresMountsFor the way beesd
  # orders after /data). The services carry cgroup containment — Nice 19,
  # CPUQuota, MemoryHigh/MemoryMax — so a backup run never disturbs a game
  # in progress; the game always wins. None of that exists yet — the disk is
  # not procured, and the photos+music trees must be measured before it is.
  # Design, disk spec and the staged verification gates:
  #   ops/plans/2026-12-14-desktop-leto-backup-host.md
  # This block is the pointer only; it is replaced by backup-volume.nix plus
  # the services.restic.backups sets when the disk is installed.

  # --- Data volume layout (/data): game libraries ---
  # The volume itself is declared in ./data-volume.nix; this block is the layout
  # inside it.
  #
  # Steam libraries are per account, not shared. One library shared between Linux
  # accounts does not work for Proton games: Wine refuses a prefix
  # (steamapps/compatdata/<appid>/pfx) that the running user does not own, and
  # Steam puts that prefix in the library where the game lives — see
  # ValveSoftware/Proton#4820 and games/steam.nix. So each account installs into
  # its own directory and keeps its own saves.
  #
  # The price of that rule — duplicate copies of the same game — is paid back by
  # the bees instance below, which collapses identical extents to one physical
  # copy without Steam or Wine noticing.
  #
  # Subvolumes are created with tmpfiles type `v` (tmpfiles.d(5)). Its exact rule:
  # create a subvolume "if the path does not exist yet, the file system supports
  # subvolumes (btrfs), and the system itself is installed into a subvolume" -
  # otherwise a plain directory, silently. The precondition holds here: /data is
  # mounted at the filesystem's fs-tree root (subvolid=5), which is a subvolume
  # by definition (btrfs(5): the top-level subvolume, ID 5, "contains everything
  # else in the filesystem"). systemd-tmpfiles-setup.service runs
  # After=local-fs.target, so /data is mounted before these lines run; that
  # ordering is why the subvolumes are created *inside* the fs-tree-root mount
  # instead of each getting its own fileSystems entry - a subvol=steam mount
  # would be attempted before the subvolume exists.
  # Because the fallback is silent, the post-boot check is a gate, not a wish:
  #   btrfs subvolume list /data        # must list steam and lutris
  #   ls -ld /data/steam/* /data/lutris/*
  #
  # sven and aaron are kid accounts (users/kid-hm.nix, malcontent-gated): 0700
  # per-account directories plus root-owned 0755 shared data means no account
  # can delete another account's games.
  systemd.tmpfiles.rules =
    let
      # Roster from the accounts this host actually defines (lib: filterExistingUsers),
      # so the rules cannot reference an account that does not exist here.
      gameUsers = (import ../../lib).filterExistingUsers config.users.users [
        "nicky"
        "aeiuno"
        "sven"
        "aaron"
      ];
    in
    [
      # btrfs subvolumes on the data volume: game libraries by engine, each
      # holding one directory per account
      "v /data/steam 0755 root root -"
      "v /data/lutris 0755 root root -"
      # Shared, root-owned game data for native and DRM-free titles: readable by
      # every account, writable by none of them. Quake3e ships engine-only in
      # nixpkgs (no pak files), so its paks live here and each account runs it as
      #   quake3e +set fs_basepath /data/shared/quake3 +set fs_homepath ~/.q3a
      "d /data/shared 0755 root root -"
      # Lutris keeps its runners and one Wine prefix per game in
      # ~/.local/share/lutris, so only the install target is per account here.
    ]
    ++ builtins.concatMap (u: [
      "d /data/steam/${u} 0700 ${u} ${u} -"
      "d /data/lutris/${u} 0700 ${u} ${u} -"
    ]) gameUsers;

  # This volume is its own btrfs filesystem, so the "/" instance that
  # roles/bees.nix declares for the system pool cannot cover it
  # (pinned nixpkgs services/misc/bees.nix:27-30: one instance per independent
  # filesystem). The bare path makes systemd start beesd@hdd only after /data is
  # mounted (RequiresMountsFor, bees.nix:127).
  #
  # Index size is per instance and is the daemon's locked memory floor: nixpkgs
  # sets MemoryMin and LimitMEMLOCK to hashTableSizeMB (bees.nix:124-125), so
  # every MiB of index is MiB of RAM that cannot be used by anything else.
  # The system pool instance keeps 1024; this one takes 256, because this box has
  # 15 GiB. free -h measured twice during this change: 1.5 GiB available with
  # 23 GiB of the 24 GiB swap in use (Studio and a bees pass running), 10 GiB
  # available with 4.8 GiB of swap in use at idle; the existing instance peaked at
  # 3.7 G in the journal. A 256 MiB index recognises 64 KiB extents, which is the
  # right granularity for multi-gigabyte game files: what matters is that two
  # copies of the same game are byte-identical in large runs, not that 4 KiB
  # tails are found.
  roles.bees.instances.hdd = {
    spec = "/data";
    hashTableSizeMB = 256;
  };

  # Nightly window instead of always-on: the two locked hash tables (1024 +
  # 256 MiB) are ~1.3 GiB of RAM that the desktop can have back by day. bees
  # checkpoints its crawl every 15 min and flushes the hash table on SIGTERM,
  # so the 06:00 stop is a clean stop and the next 02:00 run resumes
  # incrementally (roles/bees.nix, schedule option). Dedup of new game
  # installs waits until the next night; the volumes have ample headroom
  # (/ 723 GiB free, /data 288 GiB free when measured 2026-12-26).
  roles.bees.schedule.enable = true;

  # No database on this host, in either of the two places one runs on this fleet.
  #
  # 1. The fleet cluster (services/postgresql.nix) has no consumer here: this host
  #    reaches server-nike's LiteLLM proxy over the mesh (users/opencode.nix),
  #    nothing runs a proxy on this box (no unit, nothing listening on :4000), and
  #    the local cluster - PostgreSQL 18 with services.postgresql.dataDir =
  #    /data/postgres/18 (the module exports PGDATA = dataDir, pinned
  #    services/databases/postgresql.nix:764), serving
  #    `nicky` (no tables) and `postgres`, with no `litellm` database and no client
  #    connection on :5432 when measured - is not on the path anything here uses.
  #    Its on-disk size is not readable without root (the directory is 0700
  #    postgres), so it is treated as data worth preserving, not as an empty
  #    cluster to discard. Keeping the service would also create a cluster
  #    directory on the data volume, and a 2008 spindle is the wrong place for a
  #    database. Hosts that need a cluster set roles.postgres.enable = true; that
  #    is the module default, so every other host is unchanged.
  #
  # 2. nicky's user-level cluster (users/nicky/nicky-hm.nix, the units built for
  #    the home-manager LiteLLM proxy) was enabled here too, with linger keeping it
  #    up after logout. Measured: ~/.local/share/postgresql/18/logfile ends with
  #    "could not bind IPv4 address 127.0.0.1: Address already in use" / "database
  #    system is shut down" - the system cluster owns :5432, and Restart=on-failure
  #    retries every 5 s. That is why step 1 alone was not enough: removing the
  #    system cluster unblocks that one, and it was initialized with initdb
  #    --auth=trust, which lets any local process connect as superuser on a shared
  #    family desktop. It is now gated to the host that runs the home-manager proxy
  #    (userPostgresHere), so this box generates no postgresql unit at all.
  #
  # Disabling the service does not move the data. The apply sequence
  # (ops/plans/2026-12-04-desktop-leto-data-volume.md, scripts/data-volume-prepare.sh)
  # stops postgresql.service and relocates /data/postgres onto the root filesystem
  # (827 GiB free there) before the switch, so the new /data mount starts clean;
  # the old tree would otherwise sit hidden under the mount, reachable only by
  # unmounting /data as root.
  roles.postgres.enable = false;
}
