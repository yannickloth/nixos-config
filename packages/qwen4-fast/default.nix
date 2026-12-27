# Qwen4-35B-A3B fast lane: llama.cpp (sudoingX/llama.cpp qwen4-rtx3060 fork)
# + the MTP/MoE-cache launch environment, packaged for server-nike's GPU1.
#
# Why a fork: stock llama.cpp runs Qwen4-35B on a 12 GB card at ~108 tok/s
# (MoE cache + MTP); the fork's CUDA kernels are the published path to
# ~170 tok/s on a 3060 (measured 111.9 tok/s on server-nike 2026-12-27 at
# 32K with the KDE desktop on the card and a smaller MoE cache; headless +
# bigger cache is faster). The fork was diff-audited against upstream
# master b580dc116e before adoption: ~30 CUDA/scheduling/MTP files, no
# network, exec, or file-access additions; every new env gate is a
# perf/debug switch.
#
# The build uses the repo's own nixpkgs-unstable pin (the 26.05 pin's
# llama-cpp predates Qwen4 support), imported by full rev so pure eval
# accepts it.
#
# The result is a wrapper, `qwen4-fast-server`, that exports the fork's
# kernel-tuning environment (the qwen4-35b-mtp rtx-3060/env.sh short-chat
# AND deep sets, inline so the unit has no checkout dependency; stock
# llama.cpp ignores all of these) and execs llama-server. The service
# shape lives in ./home.nix.

{
  lib,
  pkgs,
  fetchFromGitHub,
  fetchurl,
  runCommand,
  ...
}:

let
  # Same nixpkgs rev the working build used (flake.lock's nixpkgs-unstable).
  pkgsPinned =
    import (builtins.getFlake "github:nixos/nixpkgs/23bf3288d87fd6d46b0f2ef6e7050b770839f5d6").outPath
      {
        system = pkgs.stdenv.hostPlatform.system;
        config.allowUnfree = true; # CUDA toolkit
      };

  # The fork, at the commit the qwen4-35b-mtp repo pins (rtx-3060/build.sh
  # TESTED). Built with the pinned nixpkgs' llama-cpp recipe (CUDA on).
  llamaServer = (pkgsPinned.llama-cpp.override { cudaSupport = true; }).overrideAttrs (old: {
    version = "1.1.1-qwen4-rtx3060";
    src = fetchFromGitHub {
      owner = "sudoingX";
      repo = "llama.cpp";
      # qwen4-rtx3060 branch, tested commit from qwen4-35b-mtp rtx-3060/build.sh
      rev = "8326b562193de2755c46e908ac4809fec089aa58";
      hash = "sha256-8or1FYUdBgzra7hFtyBXfasbym7JGxZuwMsU8DRZmSY=";
    };
    # The fork's package-lock differs from upstream's; the npm deps fetch
    # refuses wrong hashes, so pin the fork's own (build-verified).
    npmDepsHash = "sha256-DTRhawes52okfj8z8F5fhrU7KeAOUoxyAcb1xaaRyiw=";
    meta = old.meta // {
      description = "llama.cpp (sudoingX qwen4-rtx3060 fork) — Qwen4 fast-lane server";
      homepage = "https://github.com/sudoingX/llama.cpp";
    };
  });

  # MTP draft vocabulary: the 32,768 token ids the draft head scores, from
  # the qwen4-35b-mtp repo at the audited checkout (content hash pinned).
  draftVocab = fetchurl {
    url = "https://raw.githubusercontent.com/sudoingX/qwen4-35b-mtp/649abf0c5b60149034f8558efc8561bd0c250afc/rtx-3060/draft_vocab.txt";
    hash = "sha256-gJ2rF7LJfEcO001BX7+B3st/IMHntgJ6mxHt0n2fBEA=";
  };

  # The wrapper script as a plain Nix string (no heredoc: nixfmt indents
  # heredoc terminators and would silently break the build).
  serverScript = pkgs.writeShellScript "qwen4-fast-server" ''
    export LLAMA_DRAFT_VOCAB=${draftVocab}
    export LLAMA_DRAFT_VOCAB_N=32768
    export LLAMA_DRAFT_LAYER_GPU=1 LLAMA_DRAFT_ATTN_WINDOW=32768 LLAMA_KOPT_DRAFT_RING=1
    export LLAMA_MTP_TWO_SCHED=1 LLAMA_SPEC_PROMPT_SKIP=1
    export GGML_CUDA_KOPT_MISS_LATE=1 GGML_CUDA_KOPT_MOE_SWAP=1 GGML_CUDA_KOPT_MOE_RPB4=3 GGML_CUDA_KOPT_MMVQ1=1
    export GGML_CUDA_KOPT_R2MM_FEW1=1 GGML_CUDA_KOPT_R2MM_LB=1 GGML_CUDA_KOPT_R2MM_RPB8=1
    export GGML_CUDA_KOPT_HCPRE=1 GGML_CUDA_KOPT_HCSILU=1 GGML_CUDA_KOPT_HCUP=1 GGML_CUDA_KOPT_GNORM=1
    export GGML_CUDA_KOPT_SHGATE=1 GGML_CUDA_KOPT_SHGLU=1 GGML_CUDA_KOPT_SMALLK=3 GGML_CUDA_KOPT_GDN_LB=5
    export GGML_CUDA_KOPT_LI_DEC=1 GGML_CUDA_KOPT_LI_DEC_Q=1 LLAMA_KPOOL_STRIDED=1 GGML_CUDA_KOPT_FA_ROWS_DEQ=1
    export GGML_CUDA_KOPT_TOPK=1 GGML_CUDA_KOPT_TOPKV=1 GGML_CUDA_KOPT_TOPK_CHUNK_MIB=16 GGML_CUDA_KOPT_ROWS=1
    export GGML_CUDA_KOPT_GRAPH_KEY=1 GGML_CUDA_KOPT_WARM1=2 GGML_SCHED_KOPT_LATE_SYNC=1 LLAMA_KOPT_NOYIELD=1
    # the long-context set (env.sh "deep"): sparse attention reads its
    # visible range instead of a full mask, prompt ubatch chunks of 256,
    # draft reads the prompt in small ubatches. Not text-exact against
    # stock; measured clean at 256K.
    export LLAMA_KOPT_QSA_LIMIT=1 LLAMA_KOPT_QSA_CHUNK=256 LLAMA_KOPT_DRAFT_UB=512
    exec ${llamaServer}/bin/llama-server "$@"
  '';
in
runCommand "qwen4-fast-server-wrapper"
  {
    meta.mainProgram = "qwen4-fast-server";
  }
  ''
    mkdir -p $out/bin
    ln -s ${serverScript} $out/bin/qwen4-fast-server
  ''
