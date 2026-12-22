{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

{
  # Per-host build parallelism. Declare once per host instead of duplicating
  # the full nix.settings block:
  #   laptop-xps: 4  cores/8 threads, 16 GiB RAM  -> maxJobs = 4 (RAM-bound)
  #   laptop-hera: 64 GiB RAM                     -> maxJobs = 12, cores = 0
  #   laptop-p16:  128 GiB RAM                    -> maxJobs = 12, cores = 0
  options.roles.nix = {
    maxJobs = mkOption {
      type = types.ints.unsigned;
      default = 4;
      description = "Maximum number of parallel Nix jobs (nix.settings.max-jobs).";
    };
    cores = mkOption {
      type = types.nullOr types.ints.unsigned;
      default = null;
      description = "Concurrent tasks per build (nix.settings.cores). 0 = all cores; null = unset.";
    };
  };

  config = {
    environment.systemPackages = with pkgs; [
      cachix
    ];

    nix = {
      package = mkDefault pkgs.nixVersions.stable;
      settings = {
        # do builds in sandbox by default
        sandbox = mkDefault true;

        # per-host parallelism (declared via roles.nix.maxJobs/cores)
        max-jobs = mkDefault config.roles.nix.maxJobs;
        cores = mkIf (config.roles.nix.cores != null) (mkDefault config.roles.nix.cores);

        # system-features intentionally not set here: the nixpkgs default
        # already provides the full standard set (benchmark, cgroups, kvm,
        # nixos, nixos-test, reproducible-paths, sandbox, big-parallel).
        # Re-listing a subset would CONCATENATE with that default, producing
        # duplicates and failing to drop big-parallel. Leave it to the default.

        # Short timeout for unreachable binary caches so Nix doesn't hang
        # waiting 15 s × 5 retries per cache during evaluation (direnv, nixd).
        connect-timeout = 3;

        # A peer cache that is down, rebooting or off the tailnet is NOT a build
        # failure: the substituters below are a speed-up when they answer and
        # nothing more, so Nix must fall back to cache.nixos.org and then to a
        # local build. Nix defaults this to false, which turns one unreachable
        # peer into "error: unable to download ...narinfo" and aborts the whole
        # switch (seen on 2026-11-29 with desktop-leto and laptop-xps both down).
        fallback = true;

        #         # set explicit binary cache and add additional binary caches
        # CachyOS kernel binary cache; re-enable together with a
        # kernels.cachyos-bore-lto module (see the `kernels` set in flake.nix):
        # "https://attic.xuyh0120.win/lantian"
        # "https://xtruder-public.cachix.org"
        # Distributed builds over Tailscale: the three laptops are nix-serve
        # caches for each other (access to port 5000 is Tailscale-only, see
        # laptop-firewall.nix). desktop-leto now also participates: it serves
        # and substitutes from peers (has a per-host signing key in secrets/).
        # laptop-p16 is in repair and offline (2026-12-22), so its cache
        # substituter and signing key are commented out until it returns.
        substituters = [
          "http://192.168.178.36:5000/"
        ] # desktop-leto nix-serve (192.168.178.36)
        ++ (if (config.networking.hostName != "laptop-xps") then [ "http://laptop-xps:5000/" ] else [ ]) # any other hosts should use laptop-xps as a nix store cache
        ++ (if (config.networking.hostName != "laptop-hera") then [ "http://laptop-hera:5000/" ] else [ ]) # any other hosts should use laptop-hera as a nix store cache
        # laptop-p16 in repair: re-enable when the host returns.
        # ++ (if (config.networking.hostName != "laptop-p16") then [ "http://laptop-p16:5000/" ] else [ ]) # any other hosts should use laptop-p16 as a nix store cache
        ;
        #         trusted-substituters = [
        #           "https://cache.nixos.org/"
        #           "https://xtruder-public.cachix.org"
        #         ];
        trusted-public-keys = [
          "hydra.nixos.org-1:CNHJZBh9K4tP3EKF6FkkgeVYsS3ohTl+oS0Qa8bezVs="
          # Per-host nix-serve cache keys (services/nix-serve.nix): without
          # these, require-sigs rejects every path fetched from the peers.
          # laptop-p16 in repair: re-enable with its substituter when the host returns.
          # "laptop-p16-cache-1:er0G/b76dgJN1Riv22lpCSv4N46p/HlScZdVmVT2Hug="
          "laptop-hera-cache-1:74gTsymxYX+HfUZLAgdzPPhFzP55cRjcGkNSBdxVuNc="
          "laptop-xps-cache-1:7jhFyomCPUOVeewJ1Og36KLv9uEdKA+TBnIrAqnR/xk="
          "desktop-leto-cache-1:dPtolmPoc6h2cvWTuDy6MRN/at1W58+iuL51VhKcxYM="
          # lantian key, pairs with the CachyOS substituter above:
          # "lantian:EeAUQ+W+6r7EtwnmYjeVwx5kOGEBpjlBfPlzGlTNvHc="
          #"xtruder-public.cachix.org-1:+qG/fM2195QJcE2BXmKC+sS4mX/lQHqwjBH83Rhzl14="
        ];
      };

      # enable nix command and flakes
      extraOptions = ''
        experimental-features = nix-command flakes
      '';
    };
  };
}
