# Standalone home-manager configs for the users deployed standalone on
# laptop-p16 (CachyOS).
#
# Only nicky and aeiuno have accounts there. The kids (sven, aaron) are
# NixOS-only: their homes come from the NixOS hosts instead
# (hosts/*/*-configuration.nix -> home-manager.users.{sven,aaron} ->
# users/{sven,aaron}/*-hm.nix), so they deliberately have no output here. Do
# not re-add them: mkHome hardcodes commonHm.isCachyOS = true, so an output
# built here would claim to be CachyOS and switch on the CachyOS-only branches
# (strata host tuning, /usr/bin/podman, user-level postgres) on a NixOS host.
#
# Base is stable nixpkgs (nixos-26.05, matching the NixOS hosts' root
# flake.nix). The adults (nicky, aeiuno) additionally get opencode,
# opencode-desktop, herdr, jetbrains-toolbox, netbeans (installed for nicky
# only) and vscode overlaid from unstable nixpkgs because those move fast
# (built-in AI features), plus pi-coding-agent, hermes-agent, magpie and
# deepseek-harness, which are packaged in-tree (packages/pi, ...) because not
# even unstable tracks their current release. See ../overlays/ai-unstable.nix.
{
  description = "Standalone home-manager configs for the users on CachyOS (laptop-p16)";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    agenix.url = "github:ryantm/agenix";
    # Strata (github.com/Niko1221/Strata) is not a flake input: packages/strata
    # fetches it directly with fetchFromGitHub, pinned to v0.2.31 (engine 0.1.80).
    # Same hermes-agent packaging inputs as the root flake (see
    # packages/hermes-agent).
    pyproject-nix.url = "github:nix-community/pyproject.nix";
    pyproject-nix.inputs.nixpkgs.follows = "nixpkgs-unstable";
    pyproject-build-systems.url = "github:pyproject-nix/build-system-pkgs";
    pyproject-build-systems.inputs.pyproject-nix.follows = "pyproject-nix";
    pyproject-build-systems.inputs.nixpkgs.follows = "nixpkgs-unstable";
    uv2nix.url = "github:pyproject-nix/uv2nix";
    uv2nix.inputs.pyproject-nix.follows = "pyproject-nix";
    uv2nix.inputs.nixpkgs.follows = "nixpkgs-unstable";
  };

  outputs = { nixpkgs, nixpkgs-unstable, home-manager, agenix, uv2nix, pyproject-nix, pyproject-build-systems, ... }:
    let
      system = "x86_64-linux";
      # Keep in sync with roles/system.nix: podman-desktop pulls electron_42,
      # which newer nixpkgs marks EOL (only the annotation is new; see the
      # comment there).
      permittedInsecure = [
        "electron-42.11.18"
      ];
      stablePkgs = import nixpkgs {
        inherit system;
        config.allowUnfree = true;
        config.permittedInsecurePackages = permittedInsecure;
      };
      unstablePkgs = import nixpkgs-unstable {
        inherit system;
        config.allowUnfree = true;
        config.permittedInsecurePackages = permittedInsecure;
      };
      hermesAgent = unstablePkgs.callPackage ../packages/hermes-agent {
        inherit uv2nix pyproject-nix pyproject-build-systems;
      };
      browseros = stablePkgs.callPackage ../packages/browseros { };
      aiOverlay = import ../overlays/ai-unstable.nix {
        inherit unstablePkgs;
        inherit hermesAgent browseros;
      };
      # Adults: stable base with the fast-moving AI tooling pulled from unstable.
      adultPkgs = stablePkgs.extend aiOverlay;
      # hostName is passed so host-specific bits (e.g. Unsloth on laptop-p16) can
      # be gated at build time via commonHm.hostName (config.networking.hostName
      # does not exist in standalone home-manager). See nicky-hm.nix isP16.
      mkHome = user: hostName: userPkgs: home-manager.lib.homeManagerConfiguration {
        pkgs = userPkgs;
        modules = [
          agenix.homeManagerModules.default
          ./${user}/${user}-hm.nix
          # isCachyOS gates the CachyOS-only host tuning (see common-hm.nix and
          # hosts/laptop-p16/cachyos/); the NixOS host leaves it false.
          { commonHm.hostName = hostName; commonHm.isCachyOS = true; }
        ];
      };

      homeConfigurations = {
        # The users that actually exist on CachyOS. See the header for why the
        # kids have no output here.
        nicky = mkHome "nicky" "laptop-p16" adultPkgs;
        aeiuno = mkHome "aeiuno" "laptop-p16" adultPkgs;
      };

      checks = {
        x86_64-linux =
          let
            inherit (nixpkgs) lib;
            # Standalone home-manager picks up the CachyOS-only key bootstrap,
            # so this is where its generated script is testable.
            scripts = {
              ssh-key-bootstrap = stablePkgs.writeText "ssh-key-bootstrap.sh"
                homeConfigurations.nicky.config.home.activation.installFamilySshKey.data;
            };
            scriptFiles = lib.attrValues scripts;
          in
          {
            # Force each user's HM evaluation (the same drvPath the deploy builds).
            eval = stablePkgs.runCommandLocal "users-eval" { } ''
              cat > $out <<EOF
              ${builtins.unsafeDiscardStringContext homeConfigurations.nicky.activationPackage.drvPath}
              ${builtins.unsafeDiscardStringContext homeConfigurations.aeiuno.activationPackage.drvPath}
              EOF
            '';

            scripts-syntax = stablePkgs.runCommandLocal "users-scripts-syntax"
              {
                nativeBuildInputs = [ stablePkgs.bash stablePkgs.shellcheck ];
              } ''
              set -euo pipefail
              ${lib.concatMapStringsSep "\n" (f: ''
                bash -n ${f}
                shellcheck -s bash -S error -e SC1091,SC2148 ${f}
              '') scriptFiles}
              touch $out
            '';
          };
      };
    in
    {
      inherit checks homeConfigurations;
    };
}
