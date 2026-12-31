# Kudu (AdventDevInc/kudu, https://usekudu.com) — open-source system
# maintenance suite: cleanup, privacy and security tools, disk analysis.
# Adults-only by request (2026-12-31): it deletes files, so it lives in the
# adults' home-manager profiles (users/nicky/nicky-hm.nix,
# users/aeiuno/aeiuno-hm.nix), not system-wide and not in the kids' lists.
#
# Not in nixpkgs and not on Flathub; upstream ships an electron-builder
# AppImage (and .deb/.rpm). Wrapped with appimageTools.wrapType2 (the
# packages/orca pattern): extracted and run inside an FHS env, hash-pinned,
# no self-update from the read-only store. The upstream desktop file keeps
# its --no-sandbox flag (the bundle's chrome-sandbox is not setuid-root
# through the wrapper).
{
  lib,
  appimageTools,
  fetchurl,
  ...
}:

let
  pname = "kudu";
  version = "3.17.0";

  src = fetchurl {
    # The asset name carries no version (unlike the .deb/.zip); `name` pins
    # what the store path and any error message show.
    name = "Kudu-${version}-x86_64.AppImage";
    url = "https://github.com/AdventDevInc/kudu/releases/download/v${version}/Kudu-x86_64.AppImage";
    hash = "sha256-85ty2Deg3V2Xl27e/wNspmGeZ9uwsoCNBDmQ9cnI+d0=";
  };

  appimageContents = appimageTools.extract {
    inherit pname version src;
  };
in
appimageTools.wrapType2 {
  inherit pname version src;

  extraInstallCommands = ''
    install -Dm444 ${appimageContents}/kudu.desktop \
      $out/share/applications/kudu.desktop

    # The bundle's own hicolor tree (16x16 through 512x512). The destination
    # names hicolor explicitly: with a trailing-slash dest that does not
    # exist yet, cp -r would copy the tree AS $out/share/icons and lose the
    # hicolor/ level the icon theme lookup needs.
    mkdir -p $out/share/icons
    cp -r ${appimageContents}/usr/share/icons/hicolor $out/share/icons/hicolor

    substituteInPlace $out/share/applications/kudu.desktop \
      --replace-fail 'Exec=AppRun' 'Exec=${pname}'
  '';

  meta = with lib; {
    description = "Open-source system cleaner, scanner and maintenance suite";
    homepage = "https://usekudu.com";
    license = licenses.mit;
    mainProgram = pname;
    platforms = platforms.linux;
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
  };
}
