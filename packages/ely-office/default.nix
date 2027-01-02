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
#     die at once. The runScript below sets APPIMAGE and execs the bundle's
#     AppRun, which then keeps its kernel copy in ~/.local/lib/ely-office
#     and picks the app (`ely-office <slug>`, or the picker when no slug is
#     given).
#
#     APPIMAGE must be an EXECUTABLE, not the extracted dir: the picker
#     starts a chosen app with `Command::new($APPIMAGE)` (crates/ely-ui/src/
#     pick.rs), and exec'ing the directory dies with EACCES (measured:
#     "pick: ElyDoc did not start: Permission denied (os error 13)" in
#     ~/.local/share/ElyOffice/ely-pick.log). So APPIMAGE is the ely-launch
#     helper added in postExtract; it re-enters the wrapped package through
#     the user's profile (PATH first, then the well-known NixOS profile
#     paths). AppRun's other uses of $image tolerate this: the basename
#     ("ely-launch") matches no app (so a bare run asks), and the updater
#     classifies a /nix/store exe as Installed::Nix (no self-updates).
#     Apps opened from another Ely app spawn their payload binary directly
#     (crates/ely-platform/src/apps.rs, APPDIR unset).
#
#  2. The payload binaries are dynamically linked; on NixOS they only run
#     inside an FHS env (measured: "Could not start dynamically linked
#     executable ... stub-ld" outside one). wrapType2's FHS env provides that.
#
# The AppRun also installs per-app menu items and a systemd user unit for
# the idle engines, with Exec lines built from $APPIMAGE. Here $APPIMAGE is
# the extracted store dir, which is a directory: every entry built that way
# died with EACCES (measured in ~/.local/share/ElyOffice/ely-pick.log:
# "pick: ElyDoc did not start: Permission denied (os error 13)" — the picker
# launches a chosen app through those very entries). The postExtract patch
# below points both Exec builders at an `ely-launch` helper added to the
# extraction: it re-enters the wrapped package through the user's profile
# (PATH first, then the well-known NixOS profile paths), so the picker,
# "Open With", and the login idle engines all work. Upstream's design is
# kept: entries live in the real XDG dirs and are refreshed at each launch.
#
# OS integration supplied here:
#  - Fonts: the FHS env symlinks the host /etc/fonts and bind-mounts /etc,
#    /run and $HOME, so fontconfig sees exactly the host's 900+ families
#    (host fonts.conf resolves profiles' share/fonts via xdg dirs).
#  - OCR: ElyPDF's bundled tesseract worker ships only eng + chi_sim/chi_tra
#    tessdata; upstream's own override is the ELY_TESSDATA env var (its
#    error says "run scripts/fetch-tessdata.sh or set ELY_TESSDATA"). The
#    runScript points it at nixpkgs traineddata, keeping the CJK pair.
#  - ElyTree drives a git CLI: ELY_GIT, the "Git program" setting, else the
#    bundle's own at <app>/bin/git (crates/ely-platform/src/git.rs — PATH is
#    never consulted). The bundled git 2.56 was verified working in the env
#    (`--version` inside the bwrap), so nothing to add for it.
#  - ElyTable's R macros spawn Rscript (ELY_RSCRIPT, then PATH; on Linux
#    nothing else is consulted — apps/ely-table/src/macros/rscript.rs), so R
#    goes into the FHS env. Shell macros spawn sh, already present.
#  - Printing needs nothing: the apps send their laid-out PDF through
#    org.freedesktop.portal.Print over the session bus (verified present on
#    this host). "Open With" on links spawns xdg-open, already in the env.
#  - No scanning: the source has no SANE support (grep over crates/, apps/).
{
  lib,
  appimageTools,
  fetchurl,
  writeShellScript,
  tesseract,
  ...
}:

let
  pname = "ely-office";
  version = "0.1.23";

  src = fetchurl {
    url = "https://github.com/ELY-Open-Source/ElyOffice/releases/download/v${version}/ElyOffice-${version}-linux-x86_64.AppImage";
    hash = "sha256-ZkRHTS2/q682du0LxgYjw+1JR8IMLxGou0xMq1uKyzs=";
  };

  # Traineddata for the bundled OCR worker: the user's languages plus the
  # two CJK ones upstream ships, so ELY_TESSDATA loses nothing.
  tessdata = tesseract.override {
    enableLanguages = [
      "eng"
      "fra"
      "nld"
      "deu"
      "chi_sim"
      "chi_tra"
    ];
  };

  appimageContents = appimageTools.extract {
    inherit pname version src;
    postExtract = ''
      # AppRun builds the per-app desktop Exec lines and the idle-engine
      # systemd unit from $APPIMAGE. $APPIMAGE is the extracted store dir
      # (the runScript below), which cannot be exec'd — those entries died
      # with EACCES ("Permission denied (os error 13)" in ely-pick.log).
      # Point both builders at a helper that re-enters the wrapped package.
      sed -i \
        -e 's|^quoted=$(printf.*|quoted="$here/ely-launch"|' \
        -e 's|^spelled=$(printf.*|spelled="$here/ely-launch"|' \
        $out/AppRun

      # Exec target for the entries AppRun writes (desktop files, systemd
      # units). The desktop and user-systemd environments carry the
      # profile's bin on PATH; fall back to the well-known NixOS profile
      # paths so launching never depends on PATH alone.
      cat >$out/ely-launch <<'LAUNCH'
      #!/bin/sh
      if command -v ely-office >/dev/null 2>&1; then
        exec ely-office "$@"
      fi
      user=$(id -un 2>/dev/null || printf '%s' "$USER")
      for dir in \
        "$HOME/.nix-profile/bin" \
        "/etc/profiles/per-user/$user/bin" \
        /nix/var/nix/profiles/default/bin \
        /run/current-system/sw/bin
      do
        if [ -x "$dir/ely-office" ]; then
          exec "$dir/ely-office" "$@"
        fi
      done
      echo "ely-launch: ely-office not found on PATH or in a NixOS profile" >&2
      exit 127
      LAUNCH
      chmod +x $out/ely-launch
    '';
  };
in
appimageTools.wrapType2 {
  inherit pname version src;

  # R: ElyTable's R macros spawn Rscript (resolved from ELY_RSCRIPT or PATH;
  # ely-table/src/macros/rscript.rs consults nothing else on Linux).
  extraPkgs = pkgs: [ pkgs.R ];

  # Custom run script: set $APPIMAGE (the bundle's AppRun requires it) and
  # hand over to that AppRun. wrapAppImage merges extra args over its own
  # defaults, so this replaces the stock "appimage-exec.sh -w" script.
  # APPIMAGE is ely-launch, not the extraction: the picker execs $APPIMAGE
  # directly (ely-ui/src/pick.rs) and a directory gives EACCES.
  runScript = writeShellScript "ely-office-apprun" ''
    export APPIMAGE=${appimageContents}/ely-launch
    export ELY_TESSDATA=${tessdata}/share/tessdata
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
