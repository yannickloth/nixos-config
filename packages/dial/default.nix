# dial (KiidxAtlas/dial, https://dial.rootatlas.dev) — a local-first,
# sandboxed terminal coding agent harness (Rust, MIT). Chat, edit, review and
# undo, against hosted APIs or local models (MLX, GGUF, Ollama, LM Studio, any
# OpenAI-compatible endpoint).
#
# Not in nixpkgs at all (neither nixos-26.05 nor nixos-unstable has the attr),
# and upstream publishes self-contained per-platform release tarballs. This
# takes the x86_64-linux GNU build, which matches the glibc of every host in
# this fleet (CachyOS and NixOS) — upstream's installer picks the active libc
# the same way, and the musl build's bundled Node needs a musl loader that
# neither host has. autoPatchelfHook rewrites the ELF interpreter and the
# libgcc/libc NEEDED entries to store paths, so it runs on NixOS too. The
# tarball also embeds Python/Node runtimes (LICENSE.python, LICENSE.node);
# a system python3 wins over the bundled one, which is why python3 is wrapped
# in, and bubblewrap is wrapped in because the sandbox disables command
# execution, never falls back unsandboxed, when it is missing.
#
# The bundled Node runtime is glibc-linked and is extracted at run time, so it
# cannot be patched by autoPatchelfHook: Node-backed features (eval.node,
# browser.node, computer worker) need a real /lib64/ld-linux, which NixOS does
# not provide. The Rust harness, the TUI and the shell tool are unaffected.
#
# A Nix-installed dial classifies itself as `nix` and declines `dial update`
# ("update the dial flake input and rebuild"); update by bumping `version` and
# `hash` here (`nix-update dial --flake`).
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeBinaryWrapper,
  versionCheckHook,
  python3,
  bubblewrap,
}:

let
  pname = "dial";
  version = "0.4.14";
in
stdenv.mkDerivation {
  inherit pname version;

  src = fetchurl {
    url = "https://github.com/KiidxAtlas/dial/releases/download/v${version}/dial-v${version}-x86_64-unknown-linux-gnu.tar.gz";
    # The release also publishes SHA256SUMS (and its .sig/.sshsig) — v0.4.14
    # does not; hash prefetched from the tarball itself (2026-12-29).
    hash = "sha256-VRb0gIfwAvFkp9JShgpqJNP436AqbUnwYW35pOh4L5A=";
  };

  # The tarball's single root directory is dial-v<version>-x86_64-unknown-linux-gnu;
  # stdenv's unpackPhase selects it as sourceRoot automatically.

  nativeBuildInputs = [
    autoPatchelfHook
    makeBinaryWrapper
    versionCheckHook
  ];

  buildInputs = [ stdenv.cc.cc.lib ];

  versionCheckProgramArg = "--version";

  installPhase = ''
    runHook preInstall

    install -Dm755 dial $out/bin/dial

    install -Dm644 LICENSE $out/share/doc/dial/LICENSE
    install -Dm644 THIRD_PARTY_NOTICES $out/share/doc/dial/THIRD_PARTY_NOTICES
    install -Dm644 README.md $out/share/doc/dial/README.md
    for f in LICENSE.node LICENSE.python Silver.LICENSE Unscii.LICENSE; do
      install -Dm644 "$f" "$out/share/doc/dial/$f"
    done

    runHook postInstall
  '';

  # --suffix, not --prefix: upstream's own rule is that a project or system
  # interpreter always wins over the bundled one, so the wrapped tools must
  # land after the user's PATH, not before it.
  postInstall = ''
    wrapProgram $out/bin/dial \
      --suffix PATH : ${
        lib.makeBinPath [
          python3
          bubblewrap
        ]
      }
  '';

  meta = {
    description = "Local-first, sandboxed terminal coding agent harness";
    homepage = "https://github.com/KiidxAtlas/dial";
    changelog = "https://github.com/KiidxAtlas/dial/blob/main/CHANGELOG.md";
    # MIT for the code; the tarball ships CC-BY-4.0 (Silver) and CC0/UnScii
    # assets behind the MIT-derived third-party notices.
    license = with lib.licenses; [
      mit
      cc-by-40
    ];
    mainProgram = "dial";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
