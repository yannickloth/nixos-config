# YourFlix (itsfoss/yourflix) — media-server-style interface for the movie
# and TV files already on the computer: point it at library folders, it
# recognises titles from the file names, fetches posters from TMDB and plays
# through the bundled mpv. No server, no account; playback needs no internet
# once the library metadata is cached.
#
# Not in nixpkgs and not on Flathub; upstream ships an AppImage (plus .deb
# and a tar.xz with an install script). Wrapped with appimageTools.wrapType2
# (the packages/orca pattern). The bundle carries its own libmpv (app/lib),
# so no system mpv is needed. Early-development software (v0.3.0, first
# release 2026-12-27): expect rough edges.
{
  lib,
  appimageTools,
  fetchurl,
  ...
}:

let
  pname = "yourflix";
  version = "0.3.0";

  src = fetchurl {
    url = "https://github.com/itsfoss/yourflix/releases/download/v${version}/YourFlix-${version}-x86_64.AppImage";
    hash = "sha256-y97FBzSF23sj3IeboEqyRU2NRs+FNiUDdsM2AKnvhkI=";
  };

  appimageContents = appimageTools.extract {
    inherit pname version src;
  };
in
appimageTools.wrapType2 {
  inherit pname version src;

  extraInstallCommands = ''
    install -Dm444 ${appimageContents}/io.github.itsfoss.YourFlix.desktop \
      $out/share/applications/io.github.itsfoss.YourFlix.desktop

    # The bundle ships a single scalable SVG at its root, not a hicolor tree.
    install -Dm444 ${appimageContents}/io.github.itsfoss.YourFlix.svg \
      $out/share/icons/hicolor/scalable/apps/io.github.itsfoss.YourFlix.svg

    # The desktop file's Exec=yourflix already matches the wrapper binary
    # (pname); nothing to substitute.
  '';

  meta = with lib; {
    description = "Netflix-style interface for the local movie and TV library, no media server";
    homepage = "https://github.com/itsfoss/yourflix";
    license = licenses.gpl3Only;
    mainProgram = pname;
    platforms = platforms.linux;
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
  };
}
