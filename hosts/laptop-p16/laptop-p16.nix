{ config, lib, ... }:

with lib;
{
  # Scrub coverage is NOT declared here: roles/btrfs.nix:142-174 computes
  # services.btrfs.autoScrub.fileSystems from config.fileSystems with mkForce
  # (`fileSystems = mkForce (` at roles/btrfs.nix:142); the comment block
  # roles/btrfs.nix:14-64 explains it, and it beats the plain
  # `services.btrfs.autoScrub.fileSystems = [ "/" ]` this
  # host's generated hardware-configuration.nix carries at :101. The computed list
  # contains NO /data for this host on purpose: /data here is mounted with
  # `x-systemd.automount` (hosts/laptop-p16/data-volume.nix:81-87, the `options` list), so a weekly
  # scrub service would pull its mount - a LUKS unlock and a disk spin-up - and
  # nixpkgs cancels a scrub on every suspend
  # (tasks/filesystems/btrfs.nix:183-186, 201-203): a 465 GiB scrub on a machine
  # that suspends starts over every week and finishes never. (Round 23,
  # B-F-5: "until first access" is not "until the user asks" - this host's
  # own units access /data at boot: postgresql.service carries
  # RequiresMountsFor=/data/postgres/18 (services/postgresql.nix:114,
  # :145-153) and is required at boot by postgresql.target (wanted by
  # multi-user.target), and the litellm proxy additionally
  # Requires=postgresql.service (both measured on the HEAD eval). As
  # configured, the volume mounts at boot on this host; the
  # scrub skip's value is that the weekly TIMER is no additional puller.)
  # Accept that, and
  # watch this spindle with smartctl.
  # The two hatches on the computed list are roles.btrfs.autoScrub.extraFileSystems
  # (add a target, accepting the weekly unlock) and roles.btrfs.autoScrub.skipFileSystems
  # (drop a computed target). Set
  # `roles.btrfs.autoScrub.extraFileSystems = [ "/data" ];` if you want the scrub here
  # anyway.

  imports = [
    # Include the results of the hardware scan.
    ./hardware-configuration.nix

    # Shared family-laptop module set (IVP; see the file header for the deltas).
    ../../environments/family-laptop.nix

    # Pinned age host identity (services/host-age.nix): the keypair in
    # ssh-keys/hosts/laptop-p16 is pinned as the /etc/ssh host key (private key installed per
    # secrets-structure/README.md) and audited against secrets.nix at build time.
    ../../services/host-age.nix
    {
      services.hostAge = {
        enable = true;
        pubKey = ../../ssh-keys/hosts/laptop-p16.pub;
      };
    }

    # laptop-p16-only modules.
    ../../apps/benchmark.nix
    ../../apps/obs-studio.nix
    ../../apps/wine.nix

    # LiteLLM rank gateway (services/litellm-proxy.nix): the same proxy
    # server-nike runs. This host's opencode/pi use the local gateway on
    # loopback; that proxy delegates to server-nike first and falls back to the
    # local deployments when server-nike is unreachable.
    ../../services/litellm-proxy.nix

    # Proprietary NVIDIA driver, kernel and driver from one evaluation. The same
    # module is used by server-nike: both GPUs are Ampere (sm_86), and the
    # kernel/driver pairing must not drift between the two hosts.
    ../../hardware/nvidia_ampere.nix

    # /data: second LUKS+btrfs volume, carries podman's graphroot (see the file
    # header). The CachyOS install uses hosts/laptop-p16/cachyos/
    # automount-data.sh for the same thing.
    ./data-volume.nix
    # commonHm.hostName: home-manager modules cannot reach
    # config.networking.hostName, so the host name is passed explicitly. It
    # gates host-specific HM (Unsloth/Strata/CLM on laptop-p16).
    {
      home-manager.users.aeiuno = {
        imports = [ ../../users/aeiuno/aeiuno-hm.nix ];
        commonHm.hostName = "laptop-p16";
      };
    }
    {
      home-manager.users.nicky = {
        imports = [ ../../users/nicky/nicky-hm.nix ];
        commonHm.hostName = "laptop-p16";
      };
    }
    {
      home-manager.users.sven = {
        imports = [ ../../users/sven/sven-hm.nix ];
        commonHm.hostName = "laptop-p16";
      };
    }
    {
      home-manager.users.aaron = {
        imports = [ ../../users/aaron/aaron-hm.nix ];
        commonHm.hostName = "laptop-p16";
      };
    }
  ];
  # In this file comes everything that is specific to this host.
  # GPU passthrough for the Unsloth Studio container
  # (packages/unsloth-studio/container.nix, --device nvidia.com/gpu=all): the
  # module writes the CDI spec at boot (/var/run/cdi) and registers it in
  # containers.conf. The CachyOS install gets the same from the distro's
  # nvidia-container-toolkit instead, so this line only matters on NixOS.
  hardware.nvidia-container-toolkit.enable = true;

  networking.hostName = "laptop-p16"; # Define your hostname.

  # Syncthing device name for this host (see services/syncthing/pool.nix).
  services.syncthing.self = "laptop-p16";

  # Browser profiles stay on disk. psd was disabled on ALL hosts on
  # 2026-12-15: during a Strata load this host ran with ~3 GiB of RAM free, and
  # a tmpfs copy of the Firefox profiles competed with exactly that. The knob
  # stays, so one line re-enables this host (see roles/psd.nix).
  roles.psd.enable = false;

  # No hugetlb pool: the served model is NemoChonk (strata-nemochonk), whose
  # host tier pins experts with cudaHostAlloc, not MAP_HUGETLB. A reserved
  # pool would only park RAM that normal allocations cannot use (the old 44 GiB
  # pool served the main engine's Swift 1.5 / Qwen3.8-Flash-Next arena). Keep
  # it explicitly at zero so a switch clears any reservation left from boot.
  boot.kernel.sysctl."vm.nr_hugepages" = 0;

  # While the Strata engine loads, it faults in model file pages and locks
  # them (mlock), sharing the host with the desktop. A high swappiness
  # (CachyOS runs 100-150) spends that load time compressing anonymous pages
  # into zram instead of dropping file cache, which is what the 14-minute cold
  # load on the live CachyOS install is (measured 2026-11-22: 869 s vs 116 s on
  # server-nike). The live equivalent is /etc/sysctl.d/99-performance.conf
  # (hosts/laptop-p16/cachyos).
  # mkForce: hosts/laptop-p16/hardware-configuration.nix (generated by
  # nixos-generate-config) carries a plain `"vm.swappiness" = 10` of its own, and
  # two plain definitions of one kernel sysctl are a hard eval error
  # ("defined multiple times while it's expected to be unique"). Same value
  # today, so this is determinism, not a tuning change: the host file states the
  # reason, so it wins; regenerating the hardware file cannot break the build.
  # mkForce goes INSIDE mkIf: `mkForce (mkIf …)` hands the option the raw
  # `{ _type = "if"; … }` descriptor as its value ("not of type `sysctl option
  # value'"), while `mkIf … (mkForce 10)` is a conditional definition at the
  # force priority, which is what merges against the generated file.
  boot.kernel.sysctl."vm.swappiness" = lib.mkIf (config.home-manager.users.nicky.strata.enable
    or false
  ) (lib.mkForce 10);

  # 128 GiB RAM -> /tmp in RAM. Volatile by nature, so no cleanOnBoot wipe
  # (deleting psd's tens of thousands of small profile files was slow at boot).
  # 16 GiB, not 50%: the default 62.7 GiB sat between the desktop and the
  # Strata load for reclaim (10.2 GiB in use, 2026-11-22).
  boot.tmp.useTmpfs = true;
  boot.tmp.tmpfsSize = "16G";
  boot.tmp.cleanOnBoot = false;

  # Bootloader — keep 5 generations max to prevent EFI partition fill-up.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.systemd-boot.configurationLimit = 5;

  # 128 GiB RAM -> parallel builds with all cores.
  roles.nix.maxJobs = 12;
  roles.nix.cores = 0;

  # Unlimited locked-memory limit for the process that pins the model's host
  # RAM (CUDA host allocations and memory locking):
  # - PAM login limits cover interactive shells after login/reboot.
  # - systemd's system-wide default also raises the limit for the user manager
  #   and all user units (including the strata service and any systemd-run
  #   scopes), which PAM alone does not reach on a graphical session.
  security.pam.loginLimits = [
    {
      domain = "nicky";
      item = "memlock";
      type = "-";
      value = "unlimited";
    }
  ];
  security.pam.services.sddm.limits = [
    {
      domain = "nicky";
      item = "memlock";
      type = "-";
      value = "unlimited";
    }
  ];
  # systemd's defaults raise the limit for the system manager (and thus the
  # user@.service) and for the user manager, which PAM alone does not reach on
  # a graphical session. nixos-26.05 has systemd.settings.Manager for the
  # system instance and systemd.user.extraConfig for the user instance.
  systemd.settings.Manager.DefaultLimitMEMLOCK = "infinity";
  systemd.user.extraConfig = "DefaultLimitMEMLOCK=infinity";

  # nicky's always-on Orca runtime server (packages/orca/home.nix,
  # orca.server.enable) must survive logout, which needs lingering. The
  # standalone CachyOS deployment enables this in activation instead.
  users.users.nicky.linger = true;
  # aeiuno's opencode background service (users/opencode-serve.nix) must run
  # without a login, on every host — same linger mechanic.
  users.users.aeiuno.linger = true;

  # The Orca runtime server listens on TCP 6768 and is meant to be reached only
  # by Tailscale peers (other laptops pair to it over the mesh), same CGNAT gate
  # as nix-serve in environments/laptop-firewall.nix. Kept in the host rather
  # than the HM module because orca.server is a home-manager option and cannot
  # touch networking.firewall. Same for strata (:8080), unsloth-studio (:8888)
  # and kintsugi-27b (:9931, server-nike only) below: reachable from the other
  # inference host, the LAN and the tailnet (the private-range set from lib,
  # IPv6 included — the tailnet ULA fd7a::/48 reaches them over IPv6 too).
  # Loopback needs no rule: the firewall accepts lo by default.
  networking.firewall.extraInputRules = ''
    tcp dport 6768 ip saddr 100.64.0.0/10 accept
  ''
  + (import ../../lib).privateNetRules {
    tcp = [
      "8080"
      "8888"
      "4000"
    ]; # strata + unsloth studio + litellm proxy
  };

  # LiteLLM proxy: the rank gateway all hosts' opencode/pi point at (see
  # services/litellm-proxy.nix for the config and docs/litellm-proxy-design.md
  # for the design).
  services.litellm-proxy.enable = true;
  # This host is not the primary: forward to server-nike's proxy first, so it
  # logs and prices the global AI use, and fall back to the local deployments
  # (unchanged failover) when server-nike is unreachable.
  services.litellm-proxy.delegateProxyBaseURL = "http://server-nike:4000/v1";
}
