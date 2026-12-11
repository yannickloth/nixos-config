# Declarative per-user flatpak app installation.
#
# Apps are installed per-user (flatpak --user) instead of system-wide. Malcontent
# gates sven/aaron by flatpak app id and filters per-user apps exactly like
# system ones, so the kids' allowlist (services/malcontent.nix) still applies.
#
# Per-user installs also let nicky and aeiuno run only the apps they don't
# already have from Nixpkgs (apps.flatpak.adultApps), avoiding two copies of
# the same app (one Nixpkgs, one flatpak).
#
# Install runs in each user's session (needs network). `flatpak install
# --or-update` is a no-op once the ref is already present.
#
# Each user's installation also gets the NVIDIA GL/Vulkan extension matching the
# host driver (nvidiaGlRef below). Without it Flatpak's sandbox has no GPU and
# renders on llvmpipe - silently, at software speed.
#
# Keep apps.flatpak.apps in sync with the malcontent allowlist
# (services/malcontent.nix). Browsers stay in Nix so the Firefox kid policies
# (users/kid-firefox-policies.nix) keep applying.
{ config, lib, ... }:

with lib;

let
  cfg = config.apps.flatpak;

  # The NVIDIA GL/Vulkan runtime extension the Flatpak sandbox needs on an
  # NVIDIA host. Flatpak pulls it into a user's installation on demand, but only
  # for whoever installs at the current driver version: a user whose apps landed
  # under a different driver, or whose install ran when the extension could not
  # be resolved, ends up without it and silently renders on llvmpipe - the app
  # still runs, at software speed, with the GPU idle. Measured 2026-12-11 on
  # desktop-leto: sven's net.supertuxkart.SuperTuxKart flatpak ran "ultraslow"
  # while nicky's installation had org.freedesktop.Platform.GL.nvidia-620-73-04.
  #
  # The ref is driver-pinned (620.73.04 -> ...nvidia-620-73-04...), so it is
  # derived from the driver the host actually runs instead of hardcoded, and it
  # follows the driver when the flake bumps it. Branch 1.4 is the GL extension's
  # branch for both the 470 and 620 drivers seen on this fleet.
  nvidiaGlRef =
    if lib.elem "nvidia" config.services.xserver.videoDrivers then
      "runtime/org.freedesktop.Platform.GL.nvidia-${
        lib.replaceStrings [ "." ] [ "-" ] config.hardware.nvidia.package.version
      }/x86_64/1.4"
    else
      null;
in
{
  options.apps.flatpak = {
    enable = mkEnableOption "declarative per-user flatpak app installation";

    apps = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "app/org.videolan.VLC/x86_64/stable" ];
      description = "Flatpak app refs installed per-user for the kids (sven, aaron). Kept in sync with the malcontent allowlist (services/malcontent.nix).";
    };

    adultApps = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "app/org.gnome.Calculator/x86_64/stable" ];
      description = "Flatpak app refs installed per-user for the adults (nicky, aeiuno). Must be disjoint from their Nixpkgs packages so no app is installed twice.";
    };

    overrides = mkOption {
      type = types.attrsOf (types.listOf types.str);
      default = { };
      example = {
        "org.libreoffice.LibreOffice" = [ "--filesystem=/filedrop" ];
      };
      description = "Per-app extra `flatpak override --user` CLI arguments (e.g. filesystem grants for shared folders like /filedrop). Applied for every user who has the app.";
    };
  };

  config = mkIf cfg.enable {
    services.flatpak.enable = mkDefault true;

    # Per-user flatpak installer. Evaluated per home-manager user; apps land in
    # each user's own ~/.local/share/flatpak and only for the refs on their
    # list (kids get the full malcontent-gated set, adults only the apps they
    # don't also get from Nixpkgs).
    home-manager.sharedModules = [
      (
        {
          config,
          pkgs,
          lib,
          ...
        }:
        let
          userApps =
            {
              nicky = cfg.adultApps;
              aeiuno = cfg.adultApps;
              sven = cfg.apps;
              aaron = cfg.apps;
            }
            .${config.home.username} or [ ];

          # Installed alongside the apps but deliberately not part of userApps:
          # this is a runtime ref, and appIdsOf/overrides only understand app
          # refs. Every user who gets apps also gets the driver-matched GL
          # extension, so nobody has to run `flatpak install` by hand after a
          # driver bump to stop rendering on llvmpipe.
          extraRefs = lib.optional (nvidiaGlRef != null) nvidiaGlRef;
          userOverrides =
            let
              ids = (import ../lib).appIdsOf userApps;
            in
            mapAttrsToList (id: args: {
              inherit id args;
            }) (filterAttrs (id: _: builtins.elem id ids) cfg.overrides);
        in
        {
          config = lib.mkIf (userApps != [ ]) {
            systemd.user.services.flatpak-install = {
              Unit = {
                Description = "Install per-user flatpak apps for ${config.home.username}";
                # No After=network-online.target here: that target lives in the
                # system manager, so ordering on it from a *user* unit is inert.
                # The installer retries instead (and runs again next login if it
                # gave up).
              };
              Install.WantedBy = [ "default.target" ];
              Service = {
                Type = "oneshot";
                RemainAfterExit = true;
                ExecStart = pkgs.writeShellScript "flatpak-install-user" ''
                  set -u
                  FLATPAK="${pkgs.flatpak}/bin/flatpak"
                  # Apps that kept failing after the retries. The unit fails at
                  # the end if any did, but only AFTER trying every app: with
                  # `set -e` (the previous behaviour) one bad id aborted the
                  # whole loop and silently skipped every app after it, which
                  # is how five configured apps were never installed.
                  failed=""
                  retry() {
                    local i=0
                    until "$@"; do
                      i=$((i + 1))
                      if [ "$i" -ge 3 ]; then
                        echo "flatpak: giving up after $i attempts: $*" >&2
                        return 1
                      fi
                      sleep 10
                    done
                  }
                  # No network here means every install fails identically;
                  # surface it once instead of 3x per app.
                  if ! retry "$FLATPAK" remote-add --user --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo; then
                    echo "flatpak: remote flathub unavailable - skipping installs, will retry next login" >&2
                    exit 1
                  fi
                  ${concatStringsSep "\n" (
                    map (app: ''
                      echo "flatpak: ensuring ${app} for ${config.home.username}"
                      retry "$FLATPAK" install --user --noninteractive --or-update flathub ${escapeShellArg app} \
                        || failed="$failed ${app}"
                    '') (userApps ++ extraRefs)
                  )}
                  ${concatStringsSep "\n" (
                    map (o: ''
                      echo "flatpak: override ${o.id}"
                      retry "$FLATPAK" override --user ${escapeShellArgs o.args} ${escapeShellArg o.id} \
                        || failed="$failed override:${o.id}"
                    '') userOverrides
                  )}
                  if [ -n "$failed" ]; then
                    echo "flatpak: these could not be installed:$failed" >&2
                    echo "flatpak: check the id resolves: flatpak remote-info flathub app/<id>/x86_64/stable" >&2
                    exit 1
                  fi
                '';
              };
            };
          };
        }
      )
    ];
  };
}
