# Ely Office (ELY-Open-Source/ElyOffice, https://office.elygpui.com) —
# offline-first office suite in Rust + GPUI: ElyDoc (word), ElyTable (sheets),
# ElyShow (slides), ElyPDF, ElyMail, ElyTree (git), ElyMark (markdown). The
# doc/sheet/slide engines run on a bundled LibreOfficeKit; PDF on MuPDF.
#
# Not in nixpkgs and not on Flathub; upstream ships one AppImage (plus .rpm
# and an Arch .pkg.tar.zst) that carries all seven apps. Wrapped with
# appimageTools.wrapType2, but NOT with its stock run script, for two reasons
# measured on the v0.1.23 bundle:
#
#  1. The bundle's AppRun is a custom launcher, not electron-builder's. It
#     requires $APPIMAGE (`image=${APPIMAGE:?...}`), which the stock
#     wrapType2 run script (appimage-exec.sh -w) never sets — the app would
#     die at once. The runScript below sets APPIMAGE to the extracted store
#     directory and execs the bundle's AppRun, which then keeps its kernel
#     copy in ~/.local/lib/ely-office and picks the app (`ely-office <slug>`,
#     or the picker when no slug is given).
#
#  2. The payload binaries are dynamically linked; on NixOS they only run
#     inside an FHS env (measured: "Could not start dynamically linked
#     executable ... stub-ld" outside one). wrapType2's FHS env provides that.
#
# Known limitation, upstream's design rather than this package's: AppRun
# installs per-app menu items and a systemd user unit whose Exec references
# $APPIMAGE — here the extracted store dir, which /usr/bin/env cannot exec.
# The postExtract patch below redirects both installs to a scratch dir under
# /tmp so they do not shadow the working entries. Launch the suite through
# the "Ely Office" menu entry (picker) or `ely-office <slug>`.
{
  lib,
  appimageTools,
  fetchurl,
  writeShellScript,
  ...
}:

let
  pname = "ely-office";
  version = "0.1.23";

  src = fetchurl {
    url = "https://github.com/ELY-Open-Source/ElyOffice/releases/download/v${version}/ElyOffice-${version}-linux-x86_64.AppImage";
    hash = "sha256-ZkRHTS2/q682du0LxgYjw+1JR8IMLxGou0xMq1uKyzs=";
  };

  appimageContents = appimageTools.extract {
    inherit pname version src;
    postExtract = ''
      # AppRun writes per-app menu items ($data/applications) and a systemd
      # user unit ($units) whose Exec lines point at $APPIMAGE. With
      # APPIMAGE set to the extracted store dir (see the runScript below),
      # those entries cannot exec anything on NixOS, and the menu copies in
      # ~/.local/share would shadow the working one this package installs in
      # the profile. Redirect both write targets to a scratch dir: the apps
      # still launch (the picker and `ely-office <slug>`), and the kernel
      # copy in ~/.local/lib/ely-office — upstream's, needed by the engines —
      # stays untouched.
      substituteInPlace $out/AppRun \
        --replace-fail 'data=''${XDG_DATA_HOME:-$HOME/.local/share}' \
                       'data=/tmp/ely-office-scratch/data' \
        --replace-fail 'units=''${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user' \
                       'units=/tmp/ely-office-scratch/systemd/user'
    '';
  };
in
appimageTools.wrapType2 {
  inherit pname version src;

  # Custom run script: set $APPIMAGE (the bundle's AppRun requires it) and
  # hand over to that AppRun. wrapAppImage merges extra args over its own
  # defaults, so this replaces the stock "appimage-exec.sh -w" script.
  runScript = writeShellScript "ely-office-apprun" ''
    export APPIMAGE=${appimageContents}
    exec ${appimageContents}/AppRun "$@"
  '';

  extraInstallCommands = ''
    install -Dm444 ${appimageContents}/ely-office.desktop \
      $out/share/applications/ely-office.desktop

    # One 512x512 icon per app (the bundle keeps them under each app's own
    # share tree); the main entry's Icon=ely-doc resolves to the first.
    for slug in ely-doc ely-table ely-show ely-pdf ely-mail ely-tree ely-mark; do
      install -Dm444 \
        ${appimageContents}/''${slug}/share/icons/hicolor/512x512/apps/''${slug}.png \
        $out/share/icons/hicolor/512x512/apps/''${slug}.png
    done

    substituteInPlace $out/share/applications/ely-office.desktop \
      --replace-fail 'Exec=AppRun' 'Exec=${pname}'
  '';

  meta = with lib; {
    description = "Offline-first office suite in Rust + GPUI: documents, sheets, slides, PDF, mail, git, markdown";
    homepage = "https://office.elygpui.com";
    license = licenses.mit;
    mainProgram = pname;
    platforms = platforms.linux;
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
  };
}
