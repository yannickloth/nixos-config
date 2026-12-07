# ArtCraft "Crafting Apps" (https://getartcraft.com/apps): seventeen pure-Rust,
# clean-room reimplementations of familiar creative tools, published by
# storytold as per-platform tarballs (no source build we want to pay for: each
# is a large Rust + wgpu workspace).
#
# Every app lands in its own derivation that installs:
#   $out/bin/<app>         — the GUI app: a wrapper (see below) around the
#                            real binary <app>.bin (wgpu/OpenGL rendering)
#   $out/bin/<app>-cli     — headless agent (MCP server, scripting, exports),
#                            likewise a wrapper around <app>-cli.bin
#   $out/share/applications/ — desktop entry (Exec=<pname> resolves via PATH)
#   $out/share/icons/hicolor/  — hicolor icon set at multiple sizes
#   $out/share/metainfo/       — AppStream metainfo (flatpak store listings)
#   $out/share/mime/packages/  — MIME type registration
#   $out/share/{bash-completion,fish,zsh,man}/ — CLI shell completions and
#                            man pages, when the app ships them (photocraft,
#                            soundcraft, anicraft, cadcraft)
#
# Update one app: `nix-update --flake <pname>` bumps version + hash together.
# Run it one app per invocation, never in a loop over several apps: with two
# apps still pinning the same version string, its blind file-wide string
# replacement overwrites the OTHER app's version line (recovered this way once
# on 2026-10-29; hashes were unaffected because they are unique strings).
#
# The tarball bundles both the GUI and CLI binaries. The CLI is useful for MCP
# integration (designcraft-cli mcp, photocraft-cli mcp, etc.) — previously
# hidden inside the AppImage FHS sandbox. No FHS extras, no CachyOS flags.
#
# Font discovery (relevant to the runtimeLibs choice below):
# - The document-font catalogs (Add Text's font picker, WordCraft's font
#   box, ...) come from craft-font-catalog: a pure-Rust bounded scan of the
#   platform's font folders (/usr/share/fonts, ~/.local/share/fonts, every
#   $XDG_DATA_DIRS/*/fonts, the <dir> entries of /etc/fonts/fonts.conf).
#   The scan has a hard 64 MiB budget of LISTED font bytes shared by at most
#   16 roots, walked LIFO (the last roots first), and it skips symlinks,
#   collections and licence-restricted faces. On a host whose
#   /usr/share/fonts is multi-gigabyte (CachyOS), the default roots burn the
#   whole budget inside the first alphabetically-DFS'd directories, so the
#   picker ends up with the built-in faces plus a few stragglers. The fix on
#   this fleet: users/craft-fonts.nix builds a curated flat corpus of a few
#   hundred useful faces (~/.local/share/craft-fonts-corpus/fonts, real
#   files, under the budget) and the wrapper below prepends its parent to
#   XDG_DATA_DIRS, which lands it in the first 16 roots near the LIFO front
#   so the whole corpus lists.
# - The text-heavy GUIs (PhotoCraft, VectorCraft, FigCraft, WordCraft)
#   additionally dlopen libfontconfig.so.1 (fontique's fontconfig backend,
#   for interface/system font candidates). On NixOS nothing provides
#   /usr/lib/libfontconfig.so.1, so fontconfig's lib output and freetype
#   (its dependency chain) are in runtimeLibs; on CachyOS the same libraries
#   resolve, ahead of the distro's, from the Nix closure.
# - The apps shape fonts with the pure-Rust skrifa/read-fonts/harfrust stack
#   and ship epaint_default_fonts (Ubuntu Light, Hack) as the last-resort
#   fallback.
#
# The binaries are linked against a distro glibc: their ELF interpreter is
# /lib64/ld-linux-x86-64.so.2 (a stub on NixOS, hence "NixOS cannot run
# dynamically linked executables ... out of the box") and their NEEDED set is
# libc.so.6 + libm.so.6 + libgcc_s.so.1 (libasound.so.2 on the audio apps),
# with no RPATH. The GUIs additionally dlopen their whole display/rendering
# stack at run time (wayland, xkbcommon, the Vulkan loader, EGL, xcb/X11,
# gbm/drm, and mesa + libLLVM for the OpenGL fallback); soundcraft forces the
# X11 backend and so also needs the x11-dl extension libraries.
#
# So every binary is patched to use NixOS's glibc dynamic linker, then installed
# as <name>.bin plus a tiny <name> wrapper that sets LD_LIBRARY_PATH to the
# runtime stack (runtimeLibs below) and execs the real binary. Using the normal
# kernel loader instead of invoking ld-linux-x86-64.so.2 directly is required:
# some Craft binaries (notably PhotoCraft) have internal startup logic that
# breaks when they are launched through the dynamic linker as if they were a
# shared object, causing every command-line argument to be misinterpreted.
# GPU driver libraries are deliberately NOT in LD_LIBRARY_PATH: the wrapper
# resolves them per host OS at run time. On NixOS, the Vulkan ICD and EGL
# vendor dispatch resolve through the system's /run/opengl-driver mechanisms
# (hardware.graphics.enable), so the wrapper follows the host's driver. On
# distros without that directory (laptop-p16 runs CachyOS + standalone
# home-manager, users/flake.nix) the wrapper adds this closure's mesa Vulkan
# ICDs and EGL vendor config to the search, keeping the distro's own driver
# dirs so a vendor stack (e.g. NVIDIA under /usr/share) still works, with
# mesa's lavapipe as the guaranteed software fallback.
{ pkgs
,
}:

let
  inherit (pkgs) lib fetchurl stdenvNoCC glibc patchelf;

  # Runtime library search path for the wrappers (see file header): glibc
  # covers the NEEDED set (nixpkgs builds libgcc_s inside glibc); alsa-lib
  # the audio apps; the rest what the GUIs dlopen at run time, ending in the
  # mesa/LLVM chain behind the OpenGL fallback (libgallium NEEDs libLLVM and
  # libstdc++, so both must be reachable even on GPU hosts, where the EGL
  # vendor dispatch loads mesa alongside the GPU vendor).
  #
  # No native font libraries were needed for the pure-Rust document-font
  # scan, but the text-heavy GUIs dlopen libfontconfig.so.1 (fontique's
  # fontconfig backend — see the file header's "Font discovery" section), so
  # fontconfig's lib output and freetype (its dependency chain) are in the
  # search path. On CachyOS they resolve ahead of the distro's copies.
  runtimeLibs = with pkgs; [
    glibc
    alsa-lib
    wayland
    libxkbcommon
    vulkan-loader
    libglvnd
    libxcb
    # X11 + x11-dl's dlopen set for winit's X11 backend: some apps
    # (soundcraft) build winit with the backend forced to X11, so this must
    # resolve too. Top-level libx* names: the xorg.* aliases are deprecated
    # in 26.05 and the build warns on every evaluation.
    libx11
    libxau
    libxdmcp
    libxext
    libxfixes
    libxi
    libxrandr
    libxrender
    libxcursor
    libxtst
    expat
    zlib
    zstd
    xz
    bzip2
    libxml2
    libdrm
    mesa
    libgbm
    libffi
    libpciaccess
    lm_sensors
    libxshmfence
    elfutils
    llvmPackages_21.llvm.lib
    gcc.cc.lib
    systemdMinimal
    dbus.lib
    fontconfig.lib
    freetype
  ];

  libraryPath = builtins.concatStringsSep ":" (map (d: "${d}/lib") runtimeLibs);

  mkCraftApp =
    { pname
    , version
    , hash
    , description
    ,
    }:
    let
      src = fetchurl {
        url = "https://github.com/storytold/${pname}/releases/download/v${version}/${pname}-${version}-linux-x86_64.tar.gz";
        # x86_64 build only; upstream ships -linux-aarch64.tar.gz and .deb/.rpm too.
        inherit hash;
      };
    in
    stdenvNoCC.mkDerivation {
      inherit pname version src description;

      nativeBuildInputs = [ patchelf ];

      # The tarball extracts into <pname>-<version>-linux-x86_64/ with a
      # conventional layout: bin/, share/applications/, share/icons/hicolor/,
      # share/metainfo/, share/mime/packages/, share/doc/<pname>/. Some apps
      # add share/{bash-completion,fish,zsh,man}/ (CLI completions and man
      # pages), share/thumbnailers/ and — pdfcraft only — share/pdfcraft/
      # (OCR models); every copy below is guarded on existence.

      installPhase = ''
                mkdir -p $out/bin $out/share/applications $out/share/icons/hicolor \
                         $out/share/metainfo $out/share/mime/packages
                # Copy both GUI and CLI binaries verbatim
                cp bin/* $out/bin/

                # Patch each ELF to use NixOS's glibc dynamic linker and wrap it with
                # an LD_LIBRARY_PATH script (see file header for why). The heredoc body
                # is column-0 (shebangs must start at byte 0). Note this is an indented
                # Nix string, where a lone backslash is literal, and the build-time
                # heredoc must see \$@ to keep "$@" out of expansion (inside a phase
                # $@ is the phase name itself, so never leave it bare here).
                for f in $out/bin/*; do
                  # Only wrap real ELF executables; leave anything else upstream
                  # might ever ship in bin/ untouched.
                  [ "$(head -c 4 "$f" | od -An -tx1 | tr -d ' \n')" = "7f454c46" ] || continue
                  mv "$f" "$f.bin"
                  patchelf --set-interpreter ${glibc}/lib/ld-linux-x86-64.so.2 "$f.bin"
                  cat > "$f" <<EOF
        #!${stdenvNoCC.shell}
        export LD_LIBRARY_PATH="${libraryPath}${"\\\${LD_LIBRARY_PATH:+:\\\$LD_LIBRARY_PATH}"}"
        # Font corpus for the document-font catalog (users/craft-fonts.nix):
        # a curated flat directory of the system's useful faces, under the
        # catalog scan's 64 MiB budget. The scan walks its font roots LIFO
        # and only the first 16, so prepending the corpus parent to
        # XDG_DATA_DIRS lands it near the front; every corpus face then
        # lists in the apps' font pickers. Harmless when absent. (The \$-
        # style escapes keep the build-time heredoc from expanding these —
        # same convention as the LD_LIBRARY_PATH line.)
        if [ -d "${"\\\$HOME"}/.local/share/craft-fonts-corpus/fonts" ]; then
          if [ -z "${"\\\$XDG_DATA_DIRS"}" ]; then
            XDG_DATA_DIRS=/usr/local/share:/usr/share
          fi
          export XDG_DATA_DIRS="${"\\\$HOME"}/.local/share/craft-fonts-corpus:${"\\\$XDG_DATA_DIRS"}"
        fi
        # GPU drivers: NixOS provides /run/opengl-driver, which the nixpkgs
        # Vulkan loader and libglvnd search on their own. On distros without
        # it (CachyOS + standalone home-manager), add this closure's mesa
        # ICDs and EGL vendor config to the search, keeping the distro's own
        # driver dirs so a vendor stack (e.g. NVIDIA) still works. The gate
        # is run-time, so one derivation serves both OS layouts.
        if [ ! -d /run/opengl-driver ]; then
          craft_icds=""
          for craft_icd in ${pkgs.mesa}/share/vulkan/icd.d/*.json; do
            [ -e "\$craft_icd" ] || continue
            if [ -n "\$craft_icds" ]; then
              craft_icds="\$craft_icds:\$craft_icd"
            else
              craft_icds="\$craft_icd"
            fi
          done
          if [ -n "\$VK_ADD_DRIVER_FILES" ]; then
            VK_ADD_DRIVER_FILES="\$craft_icds:\$VK_ADD_DRIVER_FILES"
          else
            VK_ADD_DRIVER_FILES="\$craft_icds"
          fi
          export VK_ADD_DRIVER_FILES
          if [ -n "\$__EGL_VENDOR_LIBRARY_DIRS" ]; then
            __EGL_VENDOR_LIBRARY_DIRS="\$__EGL_VENDOR_LIBRARY_DIRS:${pkgs.mesa}/share/glvnd/egl_vendor.d:/usr/local/share/glvnd/egl_vendor.d:/usr/share/glvnd/egl_vendor.d"
          else
            __EGL_VENDOR_LIBRARY_DIRS="${pkgs.mesa}/share/glvnd/egl_vendor.d:/usr/local/share/glvnd/egl_vendor.d:/usr/share/glvnd/egl_vendor.d"
          fi
          export __EGL_VENDOR_LIBRARY_DIRS
        fi
        exec "$f.bin" "\$@"
        EOF
                  chmod +x "$f"
                done

                # Desktop entry: Exec=<pname> already resolves via ~/.nix-profile/bin/
                # which the desktop environment has in PATH. No substitution needed.
                cp share/applications/*.desktop $out/share/applications/

                # Icons, metainfo (AppStream), MIME types — MIME types are
                # optional (craft-anything ships none), so the copy loops
                # guard on file existence to avoid "missing destination file
                # operand" when the glob expands to nothing (failing under
                # set -e).
                cp -r share/icons/hicolor/* $out/share/icons/hicolor/
                for f in share/metainfo/*.xml; do
                  [ -e "$f" ] && cp "$f" $out/share/metainfo/
                done
                for f in share/mime/packages/*.xml; do
                  [ -e "$f" ] && cp "$f" $out/share/mime/packages/
                done
                if [ -d share/thumbnailers ]; then
                  mkdir -p $out/share/thumbnailers
                  cp share/thumbnailers/* $out/share/thumbnailers/
                fi
                # App data directory: pdfcraft ships share/pdfcraft/models/
                # (the OCR text-detection and text-recognition ONNX models,
                # with their licence texts and ATTRIBUTION.txt). Without it
                # pdfcraft's OCR has no models. Guarded, so apps without an
                # app-specific data dir are unaffected.
                if [ -d "share/${pname}" ]; then
                  mkdir -p "$out/share/${pname}"
                  cp -r "share/${pname}/." "$out/share/${pname}/"
                fi
                # Shell completions and man pages for the CLI: shipped by
                # some apps only (photocraft, soundcraft, anicraft, cadcraft
                # at the time of writing), each guarded on existence. The
                # subtrees are standard FHS (bash-completion/completions/,
                # fish/vendor_completions.d/, zsh/site-functions/, man/man1/),
                # so a recursive copy preserves the layout.
                for d in bash-completion fish zsh man; do
                  if [ -d "share/$d" ]; then
                    mkdir -p "$out/share/$d"
                    cp -r "share/$d/." "$out/share/$d/"
                  fi
                done
                if [ -d share/doc/${pname} ]; then
                  mkdir -p $out/share/doc/${pname}
                  cp -r share/doc/${pname}/* $out/share/doc/${pname}/
                fi
      '';

      # Preserve debug symbols for crash reports / coredumps
      dontStrip = true;

      meta = with lib; {
        inherit description;
        homepage = "https://getartcraft.com/apps/${pname}";
        license = with licenses; [
          mit
          asl20
        ];
        mainProgram = pname;
        # Upstream only ships x86_64 Linux; do not advertise aarch64 as
        # available even though the URL pattern supports it.
        platforms = [ "x86_64-linux" ];
        sourceProvenance = with sourceTypes; [ binaryNativeCode ];
      };
    };
in
{
  photocraft = mkCraftApp {
    pname = "photocraft";
    version = "0.24.2";
    hash = "sha256-7E3Q1Rq76Jkhzupa935tFPF5nsusCB3zDQ60NnChJ2s=";
    description = "Image editor: layers, masks, adjustment layers, type, vectors and real PSD files (clean-room Photoshop reimplementation)";
  };

  vectorcraft = mkCraftApp {
    pname = "vectorcraft";
    version = "0.25.2";
    hash = "sha256-QdYHl5vb4BL4zWAeojdiEjAmpNsO1EcarugtEUYzEDc=";
    description = "Vector illustration: SVG and PDF drawing (clean-room Illustrator reimplementation)";
  };

  filmcraft = mkCraftApp {
    pname = "filmcraft";
    version = "0.21.1";
    hash = "sha256-iZ6ILgsJ7Lt/OQOzurxh53T7nFFwdOPwxHr7G5G5oXI=";
    description = "Non-linear video editor (clean-room Premiere Pro reimplementation)";
  };

  lightcraft = mkCraftApp {
    pname = "lightcraft";
    version = "0.22.0";
    hash = "sha256-EDsxeAR752jSn4hhYwhgSjR0wwVXW9QvkiEDk58VJGw=";
    description = "Photo library and raw developer (clean-room Lightroom reimplementation)";
  };

  pdfcraft = mkCraftApp {
    pname = "pdfcraft";
    version = "0.23.2";
    hash = "sha256-gihdRb2cpFCsRTEyjUW7JfGmBjzpqO8+gMp2V46khX4=";
    description = "PDF workbench: read, organize, combine, split and secure";
  };

  effectcraft = mkCraftApp {
    pname = "effectcraft";
    version = "0.26.0";
    hash = "sha256-0XYDXv1auwqLVeOHUEqpz3HQC0+9Vi0g9o+t9v7HN1c=";
    description = "Motion graphics and visual effects (clean-room After Effects reimplementation)";
  };

  anicraft = mkCraftApp {
    pname = "anicraft";
    version = "0.3.0";
    hash = "sha256-yDt4wSk783kgrv6L3KREPPHVP+xFBJmHL8f+UkPrEU0=";
    description = "2D vector animation: timeline, tweens, symbols, buttons and ActionScript (clean-room Adobe Animate reimplementation)";
  };

  designcraft = mkCraftApp {
    pname = "designcraft";
    version = "0.22.0";
    hash = "sha256-zvOVbLvU3xCHvIRSAOWeXEeGZqQLGCnUuWWS4Af9m6Y=";
    description = "Page layout and publishing (clean-room InDesign reimplementation)";
  };

  figcraft = mkCraftApp {
    pname = "figcraft";
    version = "0.20.0";
    hash = "sha256-+UrJTUQV7VPYgHIH2cxFBhYv7H3VeAnEoZkERX8q+CY=";
    description = "Interface design and prototyping (clean-room Figma reimplementation)";
  };

  texturecraft = mkCraftApp {
    pname = "texturecraft";
    version = "0.7.0";
    hash = "sha256-5AB+HTFRNrBBPGKhLql4Jdslz08ZK4b5fCl376Ghfzs=";
    description = "3D texture painting: paint PBR materials onto models in layers, bake mesh maps and export for any engine";
  };

  materialcraft = mkCraftApp {
    pname = "materialcraft";
    version = "0.4.1";
    hash = "sha256-QxFfjT4v7o+fKbwHsDyYTC6PbQTg4ZWUOdc+xc32gw4=";
    description = "Node-based procedural materials: tileable PBR maps from noises, patterns and filters with live 2D/3D preview";
  };

  wordcraft = mkCraftApp {
    pname = "wordcraft";
    version = "0.20.2";
    hash = "sha256-kAUsM7GL7fu7HHZ7GiqWIb4hCu+hOATyyliVkbZZM5o=";
    description = "Word processing (clean-room Microsoft Word reimplementation)";
  };

  soundcraft = mkCraftApp {
    pname = "soundcraft";
    version = "0.21.0";
    hash = "sha256-hlwAQwX4cE/FVouUoo229s5cKAmgo840oC9iwH/az5g=";
    description = "Digital audio workstation: recording, editing and mixing (clean-room Pro Tools reimplementation)";
  };

  deckcraft = mkCraftApp {
    pname = "deckcraft";
    version = "0.20.0";
    hash = "sha256-O6J2y5lLWYqiDfw9MqqjmgJd7qxZrquixVwSCwfZIMg=";
    description = "Presentations and slide shows (clean-room PowerPoint reimplementation)";
  };

  cadcraft = mkCraftApp {
    pname = "cadcraft";
    version = "0.21.0";
    hash = "sha256-tjan5+WkF/PzQlFnATuEipgpuWHyE3JgNlSlUjUk3/Q=";
    description = "Computer-aided design and drafting (clean-room AutoCAD reimplementation)";
  };

  gridcraft = mkCraftApp {
    pname = "gridcraft";
    version = "0.20.0";
    hash = "sha256-yZC7gRaNUDgqxRlLCcuT20zTeiHM1RfBkPVVf1cjMWU=";
    description = "Spreadsheets and data analysis (clean-room Excel reimplementation)";
  };

  craft-anything = mkCraftApp {
    pname = "craft-anything";
    version = "0.6.1";
    hash = "sha256-g+wHMMkRfzmRIrMVxj7Uw6jTGsVb3ddMuLM80vdu9wQ=";
    description = "Software exploration and creation: study websites, apps, games and files, then build your own version with a coding agent";
  };
}
