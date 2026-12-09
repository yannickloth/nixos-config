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
    # Unsloth Studio is off on this host: it is enabled for nicky on every
    # family host (users/nicky/nicky-hm.nix), and desktop-leto had it pinned to
    # the native Vulkan backend (the GT 730 has no ROCm/CUDA path and the
    # container backend has no Vulkan passthrough) with nothing consuming it —
    # no models in /data/unsloth, the API published on loopback only. Inference
    # lives on server-nike and laptop-p16. Turning it off here also drops this
    # host's dependency on the podman graphroot in /data.
    {
      home-manager.users.nicky.unsloth-studio.enable = lib.mkForce false;
    }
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
  # Gigabyte GA-B85-HD3 · Socket 1150 · Intel B85 · Q3 2014
  # --------------------------------------------------------
  # CPU   │ Intel Core i7-4771 (Haswell-R, Q4 2014) — 4C/8T, 3.5 GHz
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
  # 2. GPU — NVIDIA GeForce GT 730 (GK208B, 2 GB GDDR5, ~49 W, no
  #       external power) installed, driven by the proprietary 470
  #       branch. Replaces the headless iGPU-only setup; serious gaming
  #       or bigger LLM offload needs a more capable PCIe card.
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
  # GeForce GT 730 (NVIDIA GK208B, Kepler) + Intel HD 4600 iGPU (i915).
  #
  # The proprietary 470 branch is the last one that supports Kepler. The
  # kernel is pinned with it: 470.256.02 carries distribution patches up to
  # Linux 7.0 only, and the kernel must come from the same nixpkgs evaluation
  # as the driver. 470 is a legacy branch: `open` stays false and nixpkgs
  # requires license acceptance, which the 580/595 branches do not.
  # mkForce: hardware/intel_graphics.nix also defines this list (["modesetting"
  # "fbdev"]), and list definitions concatenate. The nvidia module wants
  # "nvidia" to be the only driver.
  services.xserver.videoDrivers = lib.mkForce [ "nvidia" ];
  boot.kernelPackages = lib.mkForce pkgs.linuxKernel.packages.linux_6_12;
  nixpkgs.config.nvidia.acceptLicense = true;

  hardware.graphics.enable = true;

  # hardware/intel_graphics.nix force-sets the 64-bit extraPackages list, which
  # discards the nvidia module's own entries and leaves /run/opengl-driver
  # without libGLX_nvidia, libEGL_nvidia or the Vulkan ICD. A second mkForce
  # definition concatenates with it (list types merge by concatenation), so the
  # NVIDIA files return while the Intel VA-API entries stay. The module pairs
  # the driver's out with an EGL external-platform package (egl-wayland for
  # 470); egl-wayland ships one JSON, so the module's priority reversal is
  # unnecessary here. A third forced definition of this list would also
  # concatenate; removing an entry requires editing hardware/intel_graphics.nix.
  hardware.graphics.extraPackages = lib.mkForce [
    config.hardware.nvidia.package.out
    pkgs.egl-wayland
  ];

  hardware.nvidia = {
    package = config.boot.kernelPackages.nvidiaPackages.legacy_470;
    open = false;

    # KMS stays off. 470 provides no fbdev console, and an active nvidia-drm
    # mode takes the display away from fbcon. With modeset=0 the firmware
    # framebuffer (simpledrm/efifb) remains the console device, and X drives
    # the card through the nvidia X driver, which does not need KMS.
    modesetting.enable = false;
    nvidiaSettings = true;

    # Kepler has no runtime D3 power management.
    powerManagement.enable = false;
  };

  # MANGOHUD=1 adds the FPS overlay for visual verification. The former
  # DRI_PRIME=1 selected the GT 730 for nouveau/NVK offload; with the
  # proprietary driver as the only renderer it no longer applies.
  programs.steam.package = pkgs.steam.override {
    extraEnv = {
      MANGOHUD = "1";
    };
  };

  # --- Session type: force X11 (greeter + Plasma) ---
  # The 470 branch predates GBM support (added in 495), so kwin_wayland
  # cannot use it.
  # plasma6.nix defaults sddm.wayland.enable to true and desktop/xserver.nix
  # sets defaultSession = "plasma" (the Wayland session), so both are
  # overridden here with mkForce — scoped to this host only. The X11 Plasma
  # session is "plasmax11".
  services.displayManager.sddm.wayland.enable = lib.mkForce false;
  services.displayManager.defaultSession = lib.mkForce "plasmax11";

  # The Wayland session is not merely unselected here: it is kept out of the
  # greeter's session pool, so it cannot be picked at all. plasma6.nix installs
  # `kdePackages.plasma-workspace.sessions` as the session package
  # (services/desktop-managers/plasma6.nix:307), and that single output carries
  # BOTH share/xsessions/plasmax11.desktop and share/wayland-sessions/plasma.desktop
  # (kde/plasma/plasma-workspace/default.nix:100-101 moves both trees into
  # $sessions). SDDM lists each tree by its own SessionDir key
  # (services/display-managers/sddm.nix:92 for Wayland, :102 for X11), and both
  # point into the pool built from services.displayManager.sessionPackages
  # (services/display-managers/default.nix:11-35), so narrowing the package to
  # its X11 half is what removes the entry: the Wayland pool is then empty.
  #
  # providedSessions must be restated, not inherited. The pool builder verifies
  # every declared name against the package's own desktop files
  # (services/display-managers/default.nix:22-25); it derives sessionNames from
  # that same list (services/display-managers/default.nix:209), which the
  # defaultSession assertion then checks (services/display-managers/default.nix:192);
  # and the option type rejects a package whose providedSessions is empty
  # (services/display-managers/default.nix:123-127). Declaring "plasma" here
  # would fail the build; "plasmax11" is what this package now provides.
  # The check runs one way only (declared -> file): if upstream ever ships a
  # second *X11* session, it lands in the pool and is offered, which is fine —
  # it just cannot be named by defaultSession.
  #
  # Capability is deliberately untouched: kwin (which ships kwin_wayland),
  # plasma-workspace (startplasma-wayland) and qtwayland are in plasma6.nix's
  # requiredPackages, so a user can still start Wayland from a TTY. What is
  # gone is the greeter entry, i.e. the thing that dead-ended this host.
  #
  # mkForce is load-bearing, not stylistic: sessionPackages is types.listOf,
  # which merges per element and concatenates across definitions, so a plain
  # assignment would append this package to plasma6.nix's and leave
  # plasma.desktop in the pool. mkForce discards the lower-priority definition,
  # and that is what actually removes the entry.
  #
  # SDDM's own gate would not have hidden it either: its session model only
  # skips the Wayland pool when /dev/dri is missing, and this host has /dev/dri
  # (simpledrm + i915) even though the GT 730 itself exposes no DRM node.
  #
  # Scoped to this host: every other host still defaults to "plasma" (the
  # Wayland session) and keeps its session package untouched.
  services.displayManager.sessionPackages = lib.mkForce [
    (
      (pkgs.runCommandLocal "plasma-sessions-x11" { } ''
        mkdir -p "$out/share"
        cp -r ${pkgs.kdePackages.plasma-workspace.sessions}/share/xsessions "$out/share/xsessions"
      '')
      // {
        providedSessions = [ "plasmax11" ];
      }
    )
  ];

  # Nothing above fails loudly if a future nixpkgs moves the Plasma session
  # package to another option: the mkForce would keep evaluating and quietly
  # stop removing anything. This turns "no Wayland session in the pool" into an
  # evaluation-time property, checked against whatever the pool is built from.
  assertions = [
    {
      assertion =
        !(lib.any (p: lib.elem "plasma" p.providedSessions) config.services.displayManager.sessionPackages);
      message = ''
        desktop-leto: the session pool provides the "plasma" (Wayland) session
        again. This host cannot run it (GT 730 on the proprietary 470 branch, no
        GBM); extend the sessionPackages narrowing above.
      '';
    }
  ];

  # Greeter theme: leave it at the default. plasma6.nix sets "breeze", which
  # declares QtVersion=6 and loads with the Qt6 greeter this package ships.
  # The legacy bundled themes (maldives, elarun, maya) omit QtVersion, so
  # SDDM 0.21 asks for an unversioned `sddm-greeter` that does not exist and
  # silently falls back to the built-in theme — the greeter then looks unthemed
  # (journal: "requires missing .../bin/sddm-greeter. Using fallback theme").
  # Do not set services.displayManager.sddm.theme to one of those here.

  # kmscon needs a KMS device; 470 cannot render it with hwaccel (no GBM), and
  # KMS is off here for the framebuffer console. Plain getty keeps tty2-tty6
  # usable before and after X (SDDM owns tty1). Scoped to this host. This also
  # settles the console's GL cost: with hwRender on, kmscon kept a context
  # alive on the GT 730 at ~10-14 % of a core while the session composited
  # 3840x2160, and there is no console left to pay for it.
  services.kmscon.enable = lib.mkForce false;

  # No display mode is forced and none is set up by the module: the Samsung
  # LU28R55 on DP-1 advertises 3840x2160@60 as its preferred mode, so the
  # greeter and the session inherit the panel's native mode.
  #
  # What was here before, and why it is gone: the greeter's X setup forced
  # `xrandr --output DP-1 --mode 2560x1440 --rate 120`, written when the AOC
  # (2560x1440) hung off this port and flickered at 60 Hz. Two things made it
  # wrong for the Samsung. First, it is no longer this port's monitor: the AOC
  # moved to the iGPU's HDMI-A-2. Second, the `--rate 120` did not fail as the
  # trailing `|| true` assumed — xrandr resolves a named mode first and then
  # picks the *nearest* refresh rate (find_mode_for_output in xrandr.c), so
  # with no 120 Hz mode on the Samsung it silently applied 2560x1440@60 and
  # left the greeter at 2/3 of the panel, dimmed behind the monitor's "best
  # mode is 4K 60 Hz" notice. Forcing a mode here can only under-drive the
  # panel; if a specific refresh is ever needed again, put it in the per-user
  # KScreen config instead (System Settings → Display), which survives this.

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

  # --- PSU ---
  # CoolerMaster RS460-PSAP-I3 · 460 W peak / 400 W continuous · +12 V rail
  # 300 W (25 A). Peak system draw: i7-4771 (84 W) + GT 730 (49 W) +
  # rest (~50 W) ≈ 183 W on the +12 V rail — the 400 W continuous rating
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
  # (wlp1s0) and the USB dongle is mt7925u (wlp0s20u12). Stock mt76 ships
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
  # wlp1s0 / wlp0s20u12, so the former KERNEL=="wlan*" rule never fired and
  # both radios kept power save on. The USB Wi-Fi dongle needs its own rule —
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
  # This host pins its kernel in the GPU section above (linux_6_12, for the 470
  # driver). That is also safe for this card: 6.12 predates the 7.3.0/7.3.1
  # regression. The hardening below (powersave off, no ASPM, BT out of
  # autosuspend, sleep verbs refused) is version-independent. Check the version
  # with:
  #   nix eval --raw .#nixosConfigurations.desktop-leto.config.boot.kernelPackages.kernel.version
  # If the pin ever moves to 7.3.0/7.3.1, stop: use >= 7.3.2 or <= 7.2.x.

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
  # installed by home-manager) running with no login session. It was introduced for
  # Unsloth Studio, a user service that must survive logout
  # (packages/unsloth-studio/home.nix), and Studio is off on this host now, but the
  # setting is not inert: after this change the units installed for nicky here are
  # agenix.service, flatpak-install.service, nestor-mount.service (the rclone mount
  # of the NAS over Tailscale) plus the graphrag-watch and nix-gc timers, all of
  # which only run without a login session because of linger. Every host sets it.
  users.users.nicky.linger = true;

  # --- Syncthing ---
  # The shared pool.nix (services/syncthing/pool.nix) is the single source of
  # truth: desktop-leto (2 TB disk) syncs all folders in the pool — exact same
  # access config as the laptops. The module derives the folder set from the
  # pool via selectFoldersForHost, so nothing is declared here.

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
