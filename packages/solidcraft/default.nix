# SolidCraft (tangency-labs/solidcraft, https://solidcraft.io) — open-source
# parametric 3D CAD in Rust: constrained sketches on an editable timeline,
# extrude/revolve/fillet, sheet metal, assemblies and drawings, STEP/IGES/
# 3MF/STL/OBJ in and out, plus a bundled CLI (solidcraft-cli) that exposes the
# same command registry for scripts and MCP clients.
#
# Not in the pinned nixpkgs (26.05). nixpkgs-unstable carries a from-source
# build, but at 0.59.0 while upstream is at 0.76.0 (2026-12-28), and building
# that Rust workspace locally (the GUI binary alone is ~630 MB; the fleet's
# 4-core hosts have an OOM history with parallel builds) is expensive — so pin
# the released AppImage instead and wrap it as a normal derivation with
# appimageTools.wrapType2, the same pattern as packages/orca: hash-pinned,
# immutable, no self-update, no binfmt AppImage execution at build or run
# time. The bundle does NOT carry its linked libraries: its usr/lib/solidcraft
# holds only symbol data (SolidCraft.sym.gz), and both executables are
# dynamically linked — the FHS env supplies what they need (the AppImage
# excludelist set in defaultFhsEnvArgs.multiPkgs), and already provides the
# zenity and xdg-utils that upstream's own packaging expects, so extraPkgs
# stays empty.
#
# Update: bump `version` and the hash together — the URL carries ${version},
# so `nix-update --flake solidcraft` does both.
{
  lib,
  appimageTools,
  fetchurl,
  makeWrapper,
}:

let
  pname = "solidcraft";
  version = "0.76.0";

  src = fetchurl {
    url = "https://github.com/tangency-labs/solidcraft/releases/download/v${version}/solidcraft-${version}-linux-x86_64.AppImage";
    # x86_64 build only; upstream also ships solidcraft-<version>-linux-aarch64.AppImage.
    hash = "sha256-umbfrSlKyewfiMipmPgz9vH+822/5Y51Xg2Yzvt2mIs=";
  };

  # Extract the AppImage a second time (the derivation dedupes with
  # wrapType2's internal extraction) so extraInstallCommands below can install
  # the desktop entries, MIME rules and icons the bundle carries. Without it
  # the wrapper exposes only bin/solidcraft and the menu shows a generic icon.
  appimageContents = appimageTools.extract {
    inherit pname version src;
  };
in
appimageTools.wrapType2 {
  inherit pname version src;

  # appimageTools.wrapType2 only exposes bin/solidcraft. Install the entries,
  # icons, MIME rules and AppStream metadata from the bundle, and expose the
  # bundled CLI as bin/solidcraft-cli.
  #
  # No Exec= fixup: unlike most AppImages, both bundled entries already point
  # at `solidcraft` (Exec=solidcraft %f and Exec=solidcraft --open-url %u),
  # which resolves once bin/solidcraft exists.
  #
  # AppRun (the bundle's entry point) has a first-run desktop self-integration
  # that drops per-user entries and a ~/.local/bin/solidcraft-cli shim. It is
  # inert here (it needs $APPIMAGE, which wrap mode never sets); the
  # SOLIDCRAFT_NO_DESKTOP_INTEGRATION opt-out keeps it off even if that ever
  # changes, because the entries/icons/mime installed above are the
  # system-wide copies. A raw AppImage run outside this wrapper ignores that
  # env var; ./home.nix ships AppRun's permanent opt-out file and removes
  # generated leftovers, because user entries shadow the system-wide ones.
  extraInstallCommands = ''
    install -Dm444 ${appimageContents}/io.tangencylabs.solidcraft.desktop \
      $out/share/applications/io.tangencylabs.solidcraft.desktop
    install -Dm444 ${appimageContents}/usr/share/applications/io.tangencylabs.solidcraft.workshop-links.desktop \
      $out/share/applications/io.tangencylabs.solidcraft.workshop-links.desktop
    install -Dm444 ${appimageContents}/usr/share/mime/packages/io.tangencylabs.solidcraft.xml \
      $out/share/mime/packages/io.tangencylabs.solidcraft.xml
    install -Dm444 ${appimageContents}/usr/share/metainfo/io.tangencylabs.solidcraft.metainfo.xml \
      $out/share/metainfo/io.tangencylabs.solidcraft.metainfo.xml

    # App icons plus the four document-type icon sets, one cp for both.
    mkdir -p $out/share/icons/hicolor
    cp -r ${appimageContents}/usr/share/icons/hicolor/. $out/share/icons/hicolor/

    source "${makeWrapper}/nix-support/setup-hook"
    wrapProgram $out/bin/${pname} --set SOLIDCRAFT_NO_DESKTOP_INTEGRATION 1

    # AppRun dispatches to the bundled solidcraft-cli when it sees
    # SOLIDCRAFT_APPIMAGE_CLI=1; the copy inherits the wrapped entry above.
    makeWrapper $out/bin/${pname} $out/bin/${pname}-cli \
      --set SOLIDCRAFT_APPIMAGE_CLI 1
  '';

  meta = with lib; {
    description = "Open-source parametric 3D CAD application built in pure Rust";
    homepage = "https://solidcraft.io";
    changelog = "https://github.com/tangency-labs/solidcraft/releases/tag/v${version}";
    license = with licenses; [
      mit
      asl20
    ];
    mainProgram = "solidcraft";
    platforms = [
      "x86_64-linux"
    ];
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
  };
}
