{ config, lib, ... }:

{
  # Whether psd (browser profiles in RAM) should be enabled for home-manager
  # users on this host. Since 2026-12-15 psd is disabled on ALL hosts:
  # profiles in tmpfs pin RAM that inference arenas and hugepage pools need,
  # and on small hosts RAM is scarce anyway. Each host that could enable it
  # carries an explicit roles.psd.enable = false so the policy is visible
  # where it applies; one line re-enables a host if that ever changes.
  # When enabled, the profile-sync-daemon package is installed and browser
  # profiles are kept in RAM; when disabled, profiles remain on disk.
  options.roles.psd.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "Enable psd (browser profiles in RAM). Disabled on all hosts since 2026-12-15 (see roles/psd.nix).";
  };

  config = lib.mkIf config.roles.psd.enable {
    # Apply psd to every home-manager user on this host (no hardcoded user list).
    home-manager.sharedModules = [
      {
        commonHm.enablePsd = true;
      }
    ];
  };
}
