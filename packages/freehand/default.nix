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
# with no native C/CUDA dependencies. The 0.1.5 `vertex` extra (Google
# Vertex AI / Vertex AI Claude sign-in) is wired in via google-auth + requests;
# the `copilot` extra requires Python ≥3.11 and microsoft-copilot-sdk and is
# omitted here (the base package works without GitHub Copilot).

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
  version = "0.1.5";

  # PyPI sdist (the published wheel is a pure-Python py3-none-any wheel; the
  # sdist builds the same code and is the conventional source of truth).
  src = fetchurl {
    url = "https://files.pythonhosted.org/packages/46/33/df806b3fa451ff6a11c9ee0096184d8667c4908a522642c960c1b9127842/freehand_ai-0.1.5.tar.gz";
    hash = "sha256-9WF6mzpYEI8ZFKGKYbIoFOuwxP83rvl1MxVtgepogDc=";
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
    google-auth
    requests
  ];

  # CLI needs system tools (git, rg, ffmpeg) for the workspace features.
  buildInputs = [ git ripgrep ffmpeg ];

  # The wheel is built from the patched pyproject.toml (the preConfigure sed
  # above), so both the wheel's METADATA and the installed dist-info record
  # `anthropic>=1.13` without the `<2` bound. pythonRuntimeDepsCheckHook (in
  # preInstallPhases for wheel- and pyproject-format builds alike, gated only
  # by dontCheckRuntimeDeps) checks that metadata against nixpkgs'
  # anthropic 2.x and stays green with no postInstall patch.

  doCheck = false; # upstream tests are pytest-based and require network

  meta = with lib; {
    description = "An agent harness that leaves the decisions to the model, including what stays in its context";
    homepage = "https://github.com/microsoft/FreeHand";
    license = licenses.mit;
    mainProgram = "freehand";
    platforms = platforms.linux;
  };
}
