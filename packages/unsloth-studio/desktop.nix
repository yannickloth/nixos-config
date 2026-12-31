# Unsloth Desktop (Tauri 2) — upstream's Linux AppImage, wrapped with
# appimageTools.wrapType2 (the same pattern as packages/opencode-desktop and
# packages/browseros).
#
# The AppImage cannot run through appimage-run on this pin: its bundled
# WebKitGTK/libsoup stack links libnghttp2.so.14, which the AppImage does not
# ship and appimage-run's FHS environment does not provide. Measured
# 2026-12-23 on laptop-xps: `usr/bin/unsloth-studio: error while loading shared
# libraries: libnghttp2.so.14`. extraPkgs below puts nghttp2 into the wrapper's
# FHS environment.
#
# The desktop app is a native Tauri front-end over the same Studio backend that
# packages/unsloth-studio/home.nix installs (the native path): it starts the
# backend on launch (`unsloth studio --api-only -p <port>`) and stops it on
# exit, and attaches to a backend already running on that port. There is no
# Studio systemd service on these hosts. The app is version-locked to nothing
# else in the tree: bump version + hash here; the app cannot update from the
# read-only store.
{
  lib,
  appimageTools,
  fetchurl,
  runtimeShell,
  # Port of this user's Studio backend. Desktop reads UNSLOTH_DESKTOP_PORT
  # (env_override in its desktop_port_setting module) and starts/attaches to
  # the backend on that port (measured: with a backend on 18888 and this
  # variable set, preflight reports disposition=AttachedReady
  # port=Some(18888)); each user on a host gets its own port.
  port ? 8888,
  # NixOS runtime libraries for the backend process (numpy/torch imports need
  # libstdc++/libgomp/ssl; same set as the native module's installer).
  runtimeLibs ? "",
  # The interpreter shim for the prebuilt llama-server (see
  # packages/unsloth-studio/home.nix); null leaves LLAMA_SERVER_PATH unset.
  llamaServerPath ? null,
}:

let
  pname = "unsloth-desktop";
  version = "0.1.944-beta";

  src = fetchurl {
    name = "Unsloth-Desktop-Linux-${version}.AppImage";
    url = "https://github.com/unslothai/unsloth/releases/download/v${version}/Unsloth-Desktop-Linux.AppImage";
    hash = "sha256-D3xlV7ZtsvLks+FNi0sdKnAki1CneNaBrxwTuH3CXbc=";
  };

  # wrapType2 extracts the AppImage itself; extract a second time for the
  # menu entry and the icons the bundle ships.
  appimageContents = appimageTools.extract {
    inherit pname version src;
  };

  envLines = lib.concatStringsSep "\n" (
    [ "export UNSLOTH_DESKTOP_PORT=${toString port}" ]
    ++ lib.optional (runtimeLibs != "") ''
      export LD_LIBRARY_PATH="${runtimeLibs}''${LD_LIBRARY_PATH:+:''${LD_LIBRARY_PATH}}"
    ''
    ++ lib.optional (llamaServerPath != null) ''
      export LLAMA_SERVER_PATH="${toString llamaServerPath}"
    ''
  );
in
appimageTools.wrapType2 {
  inherit pname version src;

  extraPkgs = pkgs: [ pkgs.nghttp2 ];

  extraInstallCommands = ''
    # Upstream ships Unsloth.desktop with Exec=unsloth-studio; wrapType2
    # exposes bin/unsloth-desktop. Keep the bundle's Icon and StartupWMClass
    # (unsloth-studio) so the window matches the menu entry.
    install -Dm444 ${appimageContents}/Unsloth.desktop \
      $out/share/applications/unsloth-desktop.desktop
    substituteInPlace $out/share/applications/unsloth-desktop.desktop \
      --replace-fail 'Exec=unsloth-studio %u' 'Exec=${pname} %u'

    for size in 16 22 24 32 48 64 96 128 256 512; do
      install -Dm444 \
        ${appimageContents}/usr/share/icons/hicolor/''${size}x''${size}/apps/unsloth-studio.png \
        $out/share/icons/hicolor/''${size}x''${size}/apps/unsloth-studio.png
    done

    # Bake this user's Studio port and the NixOS runtime settings into the
    # launcher. wrapType2 exposes only bin/unsloth-desktop (a symlink into the
    # FHS env), so re-point it at a small launcher that exports them and execs
    # the wrapped binary. The app passes the host LD_LIBRARY_PATH to its
    # managed backend child (AppRun keeps it in UNSLOTH_HOST_LD_LIBRARY_PATH).
    target="$(readlink $out/bin/${pname})"
    if [ ! -x "$target" ]; then
      echo "${pname}: expected $out/bin/${pname} to be appimageTools.wrapType2's symlink to the wrapped FHS env, got '$target'" >&2
      exit 1
    fi
    rm $out/bin/${pname}
    cat > $out/bin/${pname} <<'WRAPPER'
    #!${runtimeShell}
    ${envLines}
    exec "@TARGET@" "$@"
    WRAPPER
    substituteInPlace $out/bin/${pname} --replace-fail '@TARGET@' "$target"
    chmod 755 $out/bin/${pname}
  '';

  meta = with lib; {
    # 0.1.944-beta (2026-12-30) adds Creative Studio — the reason for this bump.
    description = "Unsloth Desktop — native front-end for Unsloth Studio (Folders + projects, Git in chat, Creative Studio)";
    homepage = "https://github.com/unslothai/unsloth";
    license = licenses.agpl3Only;
    platforms = platforms.linux;
    mainProgram = pname;
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
  };

  # Read by packages/unsloth-studio/home.nix: the backend Studio wheel must be
  # updated when the Desktop version changes (the app rejects an older
  # desktop-protocol backend).
  passthru.desktopVersion = version;
}
