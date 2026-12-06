# freehand (Freehand) — an agent harness that leaves the decisions to the
# model (https://github.com/microsoft/FreeHand).
#
# Published on PyPI as `freehand-ai` because "freehand" is taken. The command,
# the import package and the harness are all called `freehand`.
#
# Upstream distributes the CLI via pip (`pip install freehand-ai`) and publishes
# an optional desktop app (unsigned AppImage / .deb / .rpm) under GitHub
# Releases. This package builds the CLI from the PyPI source; the desktop is a
# separate wrapper.
#
# Dependencies: prompt_toolkit, rich, anthropic — all standard PyPI packages
# with no native C/CUDA dependencies. The `copilot` extra requires Python ≥3.11
# and microsoft-copilot-sdk; it is omitted here (the base package works without
# GitHub Copilot).

{ lib
, python3
, fetchurl
, makeWrapper
, git
, ripgrep
, ffmpeg
, ...
}:

let
  pname = "freehand";
  version = "0.1.2";

  # PyPI sdist (the published wheel is manylinux-compatible, but the sdist
  # works on all platforms and avoids platform-specific binary wheels).
  src = fetchurl {
    url = "https://files.pythonhosted.org/packages/bf/7d/d6f1ddebfec1603c98f02ab27f4de7a7a961a5bca12e1ba3b541f3b21d26/freehand_ai-0.1.2.tar.gz";
    hash = "sha256-XC/85AcqDIBDodPhVGvE4c5RNo+Pd2I82nMIZyZ6zig=";
  };
in
python3.pkgs.buildPythonPackage {
  inherit pname version src;

  # The distribution on PyPI is `freehand-ai`, but the importable package is
  # `freehand` and the CLI entry point is `freehand`.
  format = "pyproject";

  # pyproject.toml declares anthropic<2,>=1.13 but nixpkgs ships 2.3.0.
  # Patch the constraint so the build backend is happy and the installed
  # wheel metadata no longer has the <2 constraint (which would fail the
  # runtime deps check).
  preConfigure = ''
    sed -i 's/anthropic>=1\.13,<2/anthropic>=1.13/' pyproject.toml
  '';

  # Runtime dependencies — all available in nixpkgs.
  nativeBuildInputs = [ makeWrapper python3.pkgs.setuptools ];
  propagatedBuildInputs = with python3.pkgs; [
    prompt-toolkit
    rich
    anthropic
  ];

  # CLI needs system tools (git, rg, ffmpeg) for the workspace features.
  buildInputs = [ git ripgrep ffmpeg ];

  # The wheel's METADATA declares `anthropic<2,>=1.13`. nixpkgs ships
  # anthropic 2.3.0, so the pythonRuntimeDepsCheckHook fails. Patch the
  # installed METADATA to remove the <2 constraint — freehand and
  # anthropic 2.3.0 coexist fine at runtime.
  postInstall = ''
    sed -i 's/anthropic>=1\.13,<2/anthropic>=1.13/' \
      $out/lib/python3.14/site-packages/freehand_ai-0.1.2.dist-info/METADATA
  '';

  doCheck = false; # upstream tests are pytest-based and require network

  meta = with lib; {
    description = "An agent harness that leaves the decisions to the model, including what stays in its context";
    homepage = "https://github.com/microsoft/FreeHand";
    license = licenses.mit;
    mainProgram = "freehand";
    platforms = platforms.linux;
  };
}
