# Aurral (lklynet/aurral, https://aurral.org) — self-hosted music app:
# discovery, library management, downloads and a built-in player. The Linux
# desktop app runs the whole server locally from the tray and also serves the
# library over the Subsonic API.
#
# Not in nixpkgs and not on Flathub; upstream ships an electron-builder
# AppImage. Wrapped with appimageTools.wrapType2 (the packages/orca pattern):
# extracted and run inside an FHS env, hash-pinned, no self-update from the
# read-only store. The upstream desktop file keeps its --no-sandbox flag
# (the bundle's chrome-sandbox is not setuid-root through the wrapper).
#
# Update: bump `version` and the hash (`nix-prefetch-url --type sha256` on
# the new asset URL gives the hash).
{
  lib,
  appimageTools,
  fetchurl,
  ...
}:

let
  pname = "aurral";
  version = "3.5.2";

  src = fetchurl {
    url = "https://github.com/lklynet/aurral/releases/download/v${version}/Aurral-linux-x86_64.AppImage";
    # x86_64 build only; upstream also ships aurral-linux-arm64.AppImage.
    hash = "sha256-GsGmjRc+Nz0f/30s0o5kuFsUE1J4Pl+yDkebcxVCz6Q=";
  };

  # Extract a second time (wrapType2 extracts internally) so
  # extraInstallCommands below can install the desktop entry and the icons
  # the bundle carries.
  appimageContents = appimageTools.extract {
    inherit pname version src;
  };
in
appimageTools.wrapType2 {
  inherit pname version src;

  extraInstallCommands = ''
    install -Dm444 ${appimageContents}/aurral.desktop \
      $out/share/applications/aurral.desktop

    # The bundle's own hicolor tree (1024x1024 only; the PWA icons under
    # resources/web/icons are not in hicolor layout and stay unused). The
    # destination names hicolor explicitly: with a trailing-slash dest that
    # does not exist yet, cp -r would copy the tree AS $out/share/icons and
    # lose the hicolor/ level the icon theme lookup needs.
    mkdir -p $out/share/icons
    cp -r ${appimageContents}/usr/share/icons/hicolor $out/share/icons/hicolor

    substituteInPlace $out/share/applications/aurral.desktop \
      --replace-fail 'Exec=AppRun' 'Exec=${pname}'
  '';

  meta = with lib; {
    description = "Self-hosted music app: discovery, library, downloads and player";
    homepage = "https://aurral.org";
    license = licenses.mit;
    mainProgram = pname;
    platforms = platforms.linux;
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
  };
}
