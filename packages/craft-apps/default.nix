# ArtCraft "Crafting Apps" (https://getartcraft.com/apps): eighteen pure-Rust,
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
# The hash update targets the named attribute, but the version replacement is
# a BLIND FILE-WIDE string substitution: if the app's OLD version string also
# appears in another app's `version = "..."` line, that line is rewritten too
# while its hash stays stale — a broken src URL, found only at build. It is
# not enough to run one app per invocation (2026-10-29, again 2026-12-23 when
# figcraft 0.20.0→0.21.0 hit deckcraft/gridcraft and cadcraft 0.21.0→0.22.1
# hit wordcraft/soundcraft, both in a sequential one-per-invocation run).
# Before bumping, check the file for another `version = "<old>"` line; after
# bumping, `git diff` the version lines and revert any app that was not the
# target.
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
{
  pkgs,
}:

let
  inherit (pkgs)
    lib
    fetchurl
    stdenvNoCC
    glibc
    patchelf
    ;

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
    {
      pname,
      version,
      hash,
      description,
      runtimePackages ? [ ],
      runtimeEnv ? { },
      vaapi ? false,
      srcOverride ? null,
    }:
    let
      src =
        if srcOverride != null then
          srcOverride
        else
          fetchurl {
            url = "https://github.com/storytold/${pname}/releases/download/v${version}/${pname}-${version}-linux-x86_64.tar.gz";
            # x86_64 build only; upstream ships -linux-aarch64.tar.gz and .deb/.rpm too.
            inherit hash;
          };

      # Optional per-app wrapper additions. Each emits nothing for the apps
      # that do not use it, so those wrappers (and their derivations) stay
      # byte-identical and nothing rebuilds when only another app grows one:
      #
      # runtimePackages — external programs the app spawns as child processes,
      #   prepended to PATH inside the wrapper (anicraft: ffmpeg, the video
      #   exporter/importer it refuses to run without). The app's own
      #   discovery order still applies; PATH is its last rung.
      # runtimeEnv — fixed environment variables (lightcraft:
      #   LIGHTCRAFT_LENSFUN_DIR). Values must be literal store paths: they
      #   are interpolated at build time, and the wrapper heredoc would
      #   expand a bare "$" while writing the file.
      # vaapi — append the host's NixOS driver tree (/run/opengl-driver/lib)
      #   to the library search for an app that dlopens libva.so.2 at run
      #   time (filmcraft hardware video decode). Appended, never prepended:
      #   the pinned libraries above keep precedence, so nothing is shadowed.
      #   A host without an iGPU (server-nike) skips the line and keeps the
      #   software-decode fallback; on CachyOS (laptop-p16, standalone
      #   home-manager) /run/opengl-driver does not exist and the distro's
      #   libva sits on the default loader path anyway.
      #
      # The \$-escapes keep the build-time heredoc from expanding the caller's
      # PATH and LD_LIBRARY_PATH (same convention as the LD_LIBRARY_PATH line
      # in the phase below).
      runtimeLines =
        (lib.optionalString (
          runtimePackages != [ ]
        ) "\nexport PATH=\"${lib.makeBinPath runtimePackages}${"\\\${PATH:+:\\\$PATH}"}\"")
        + (lib.concatStrings (lib.mapAttrsToList (name: value: "\nexport ${name}=\"${value}\"") runtimeEnv))
        + (lib.optionalString vaapi "\n[ -e /run/opengl-driver/lib/libva.so.2 ] && LD_LIBRARY_PATH=\"\\$LD_LIBRARY_PATH:/run/opengl-driver/lib\"");
    in
    stdenvNoCC.mkDerivation {
      inherit
        pname
        version
        src
        description
        ;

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
        export LD_LIBRARY_PATH="${libraryPath}${"\\\${LD_LIBRARY_PATH:+:\\\$LD_LIBRARY_PATH}"}"${runtimeLines}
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
    version = "0.25.0";
    hash = "sha256-P6L9K9YbntdwOyp/q/f+N009vyMYOI/PMGBdB2OSA4w=";
    description = "Image editor: layers, masks, adjustment layers, type, vectors and real PSD files (clean-room Photoshop reimplementation)";
  };

  vectorcraft = mkCraftApp {
    pname = "vectorcraft";
    version = "0.27.0";
    hash = "sha256-HRvqo2+3AcUDorSXO9nZpALzVXeba2iON1WoSDouGPc=";
    description = "Vector illustration: SVG and PDF drawing (clean-room Illustrator reimplementation)";
  };

  filmcraft = mkCraftApp {
    pname = "filmcraft";
    version = "0.21.1";
    hash = "sha256-iZ6ILgsJ7Lt/OQOzurxh53T7nFFwdOPwxHr7G5G5oXI=";
    description = "Non-linear video editor (clean-room Premiere Pro reimplementation)";
    # Hardware video decode: filmcraft dlopens libva.so.2 / libva-drm.so.2 at
    # run time (crates/video, strings in filmcraft.bin); without the host's
    # driver tree on the library search path it silently falls back to
    # software decode. See the runtimeLines comment above.
    vaapi = true;
  };

  lightcraft = mkCraftApp {
    pname = "lightcraft";
    version = "0.24.0";
    hash = "sha256-01AVS4DZ8osD8/ffPT0lLEJaWTQAX87iOu1tFglzn4c=";
    description = "Photo library and raw developer (clean-room Lightroom reimplementation)";
    # Lens corrections: the lensfun database the app would otherwise download
    # on first GUI start (docs/lens-profiles.md: LIGHTCRAFT_LENSFUN_DIR takes
    # "lensfun's data/db, or a Linux distribution's /usr/share/lensfun/
    # version_1"). The store copy is read-only, which is fine — the app reads
    # it and stages its own downloads elsewhere.
    runtimeEnv.LIGHTCRAFT_LENSFUN_DIR = "${pkgs.lensfun}/share/lensfun/version_1";
  };

  pdfcraft =
    let
      # A nightly prerelease, deliberately: the Scan & OCR language surface is
      # a compile-time ["en"] on the 0.23.2 stable (crates/ocr/src/ocrs.rs:32;
      # the MCP enum, the GUI dropdown and ocr_status all read it), and the
      # code that widens it — the engine list in
      # crates/engine/src/ocr/engines.rs, which offers every allow-listed
      # tesseract code whose pack the found tesseract's --list-langs reports —
      # only exists in builds from 2026-12-04 on. Revert to a stable release
      # the day one carries that code (v0.24.0 or later).
      version = "0.23.2-nightly.20261229.52478674793.1.g82d2a9414b99";
      # Nightlies ship Linux in two shapes: a flat launcher tarball (no bin/,
      # no share/, no models) and this .deb, which has the whole conventional
      # layout — real binaries in usr/lib/pdfcraft-nightly/, the OCR models in
      # usr/share/pdfcraft-nightly/models/, desktop entry, icon, metainfo.
      # The .deb is repacked into the tree the installPhase expects:
      #   bin/{pdfcraft,pdfcraft-cli}  the real ELFs. The Debian /usr/bin
      #                                launchers (FHS paths to usr/lib) are
      #                                dropped: the fleet runs exactly one
      #                                pdfcraft, so the nightly-profile
      #                                isolation they exist for is moot.
      #   share/pdfcraft/…             renamed from pdfcraft-nightly, so the
      #                                guarded app-data copy moves the OCR
      #                                models; PDFCRAFT_MODELS in runtimeEnv
      #                                pins them either way.
      #   share/applications/…         Exec=/TryExec= sed from the Debian
      #                                launcher name to bin/pdfcraft.
      deb = pkgs.fetchurl {
        url = "https://github.com/storytold/pdfcraft/releases/download/v${version}/pdfcraft-${version}-linux-x86_64.deb";
        hash = "sha256-GHdNstEObObP4S00c8mNSBj5FYYYxWcGCI5zkC6FHYM=";
      };
      srcOverride =
        pkgs.runCommand "pdfcraft-${version}-linux-x86_64.tar.gz" { nativeBuildInputs = [ pkgs.binutils ]; }
          ''
            ar x ${deb} data.tar.gz
            mkdir unpacked tree
            tar xzf data.tar.gz -C unpacked
            mkdir -p tree/bin tree/share/doc/pdfcraft
            cp unpacked/usr/lib/pdfcraft-nightly/pdfcraft tree/bin/
            cp unpacked/usr/lib/pdfcraft-nightly/pdfcraft-cli tree/bin/
            cp -r unpacked/usr/share/applications unpacked/usr/share/icons unpacked/usr/share/metainfo tree/share/
            cp -r unpacked/usr/share/doc/pdfcraft-nightly/. tree/share/doc/pdfcraft/
            mv unpacked/usr/share/pdfcraft-nightly tree/share/pdfcraft
            sed -i -e 's/^Exec=.*/Exec=pdfcraft %U/' -e 's/^TryExec=.*/TryExec=pdfcraft/' tree/share/applications/*.desktop
            mkdir tree-top
            mv tree "tree-top/pdfcraft-${version}-linux-x86_64"
            tar czf "$out" -C tree-top "pdfcraft-${version}-linux-x86_64"
          '';
    in
    mkCraftApp {
      pname = "pdfcraft";
      inherit version srcOverride;
      # The hash above is the .deb's (consumed by the repack's fetchurl);
      # mkCraftApp does not fetch with srcOverride set.
      hash = "sha256-GHdNstEObObP4S00c8mNSBj5FYYYxWcGCI5zkC6FHYM=";
      description = "PDF workbench: read, organize, combine, split and secure";
      # Scan & OCR's second engine (crates/ocr/src/tesseract.rs): an installed
      # `tesseract` the app never bundles — it finds the first one on PATH (or
      # $PDFCRAFT_TESSERACT), reads its --list-langs, and offers exactly the
      # allow-listed codes (en de fr es it pt ru zh ja ko ar nl; LANGUAGE_CODES
      # maps each to its tessdata pack; one unknown code falls back to eng).
      # Only those packs are shipped: packs for any other language would ride
      # in every craft-apps closure without PdfCraft ever addressing them (LU /
      # ltz has no allow-list entry — upstream change required). The nix
      # tesseract wrapper sets TESSDATA_PREFIX as its default environment, and
      # the OCR runner keeps that variable through its env_clear allow-list.
      runtimePackages = [
        (pkgs.tesseract5.override {
          enableLanguages = [
            "eng"
            "deu"
            "fra"
            "spa"
            "ita"
            "por"
            "rus"
            "chi_sim"
            "jpn"
            "kor"
            "ara"
            "nld"
          ];
        })
      ];
      # The nightly flavor names its model dir share/pdfcraft-nightly; the
      # repack renames it to share/pdfcraft (beside-exe search), and this
      # variable pins it regardless of the flavor's own naming ($out expands
      # in the build-time heredoc to this derivation's store path).
      runtimeEnv.PDFCRAFT_MODELS = "$out/share/pdfcraft/models";
    };

  effectcraft = mkCraftApp {
    pname = "effectcraft";
    version = "0.27.0";
    hash = "sha256-3JN0pwzBUaSgDO6i2/oOkBgcb6iddNERiQeUpiwMsoU=";
    description = "Motion graphics and visual effects (clean-room After Effects reimplementation)";
  };

  anicraft = mkCraftApp {
    pname = "anicraft";
    version = "0.3.0";
    hash = "sha256-yDt4wSk783kgrv6L3KREPPHVP+xFBJmHL8f+UkPrEU0=";
    description = "2D vector animation: timeline, tweens, symbols, buttons and ActionScript (clean-room Adobe Animate reimplementation)";
    # Video export/import: every movie command refuses without ffmpeg on the
    # PATH or ANICRAFT_FFMPEG set ("Install it from ffmpeg.org, or point
    # ANICRAFT_FFMPEG at it", docs/mcp.md Safety). PATH is the last rung of
    # that discovery; nixpkgs ffmpeg carries the WebM/MP4 encoders it needs.
    runtimePackages = [ pkgs.ffmpeg ];
  };

  designcraft = mkCraftApp {
    pname = "designcraft";
    version = "0.23.0";
    hash = "sha256-Vx+6rEd8q6+PTWWpoD4A0U/TVdusy9VBB8nFbe1PXBQ=";
    description = "Page layout and publishing (clean-room InDesign reimplementation)";
  };

  figcraft = mkCraftApp {
    pname = "figcraft";
    version = "0.21.0";
    hash = "sha256-ie/h7jz90duZr+MZQoBFBBUJod7B5krdzdPgZmLlZ7c=";
    description = "Interface design and prototyping (clean-room Figma reimplementation)";
  };

  texturecraft = mkCraftApp {
    pname = "texturecraft";
    version = "0.7.4";
    hash = "sha256-enx7/bWs1DK/mO+AWblYcA5apfpoYKImrCkCEn9GwzI=";
    description = "3D texture painting: paint PBR materials onto models in layers, bake mesh maps and export for any engine";
  };

  materialcraft = mkCraftApp {
    pname = "materialcraft";
    version = "0.5.0";
    hash = "sha256-96Ptx0n7ZQ4FBNclYBnZ9U+59ia0IPKclLj4Il/wPzk=";
    description = "Node-based procedural materials: tileable PBR maps from noises, patterns and filters with live 2D/3D preview";
  };

  wordcraft = mkCraftApp {
    pname = "wordcraft";
    version = "0.22.0";
    hash = "sha256-ROYZwQk5rzjclLEKUJLz1CeJmx2vrWEZpbgq6oANYpM=";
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
    version = "0.21.0";
    hash = "sha256-0qFoeJLWFKoi5ye5uQ1FnOVj/CcJx6P0dGLPcOFkpl4=";
    description = "Presentations and slide shows (clean-room PowerPoint reimplementation)";
  };

  cadcraft = mkCraftApp {
    pname = "cadcraft";
    version = "0.22.1";
    hash = "sha256-WRofgEHDFCyr0lhJ4ncYI7qUkLb2pIWxjrhZXlw2zSs=";
    description = "Computer-aided design and drafting (clean-room AutoCAD reimplementation)";
  };

  stencilcraft = mkCraftApp {
    pname = "stencilcraft";
    version = "0.1.1";
    hash = "sha256-SqmU+Ndn8mIbUANdEo+tnUJLAJRbFZHiEyE2RB1gTTY=";
    description = "Stencil & cut preparation studio for laser, vinyl and blade cutters";
  };

  gridcraft = mkCraftApp {
    pname = "gridcraft";
    version = "0.20.0";
    hash = "sha256-yZC7gRaNUDgqxRlLCcuT20zTeiHM1RfBkPVVf1cjMWU=";
    description = "Spreadsheets and data analysis (clean-room Excel reimplementation)";
  };

  craft-anything = mkCraftApp {
    pname = "craft-anything";
    version = "0.7.0";
    hash = "sha256-hB6ZZxZt+DQT8DZCw2dxb9Pw8BddWz3IYX1eeVArnfU=";
    description = "Software exploration and creation: study websites, apps, games and files, then build your own version with a coding agent";
  };
}
