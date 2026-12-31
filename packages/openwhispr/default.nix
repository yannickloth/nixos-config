# OpenWhispr (OpenWhispr/openwhispr, https://openwhispr.com) — open-source
# voice-to-text dictation: hotkey, speak, text lands at the cursor. Local
# speech models (Whisper/Parakeet family), BYOK cloud providers or their
# hosted cloud; MIT, the on-device part needs no account.
#
# Not in nixpkgs and not on Flathub; upstream ships an electron-builder
# AppImage (and .deb/.rpm). Wrapped with appimageTools.wrapType2 (the
# packages/orca pattern): extracted and run inside an FHS env, hash-pinned,
# no self-update from the read-only store. The upstream desktop file keeps
# its --no-sandbox flag (the bundle's chrome-sandbox is not setuid-root
# through the wrapper). The 573 MB bundle carries the local speech models'
# runtime; the model weights themselves download on first use inside the app.
{
  lib,
  appimageTools,
  fetchurl,
  ...
}:

let
  pname = "openwhispr";
  version = "1.12.8";

  src = fetchurl {
    url = "https://github.com/OpenWhispr/openwhispr/releases/download/v${version}/OpenWhispr-${version}-linux-x86_64.AppImage";
    hash = "sha256-zyXWKw1hxDA/aVR6OWc5Mvs0dwKRFQk7au4lNvLHdZg=";
  };

  appimageContents = appimageTools.extract {
    inherit pname version src;
  };
in
appimageTools.wrapType2 {
  inherit pname version src;

  extraInstallCommands = ''
    install -Dm444 ${appimageContents}/open-whispr.desktop \
      $out/share/applications/open-whispr.desktop

    # The bundle's own hicolor tree (256x256 only). The destination names
    # hicolor explicitly: with a trailing-slash dest that does not exist yet,
    # cp -r would copy the tree AS $out/share/icons and lose the hicolor/
    # level the icon theme lookup needs.
    mkdir -p $out/share/icons
    cp -r ${appimageContents}/usr/share/icons/hicolor $out/share/icons/hicolor

    # The desktop file's id is open-whispr (Icon= and StartupWMClass=); the
    # wrapper binary is `openwhispr` (pname), so point Exec at it.
    substituteInPlace $out/share/applications/open-whispr.desktop \
      --replace-fail 'Exec=AppRun' 'Exec=${pname}'
  '';

  meta = with lib; {
    description = "Open-source voice-to-text dictation with local or cloud speech recognition";
    homepage = "https://openwhispr.com";
    license = licenses.mit;
    mainProgram = pname;
    platforms = platforms.linux;
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
  };
}
