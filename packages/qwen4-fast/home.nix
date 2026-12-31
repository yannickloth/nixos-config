# home-manager module for the Qwen4-35B-A3B fast lane (packages/qwen4-fast).
#
#   imports = [ ../../packages/qwen4-fast/home.nix ];
#   qwen4-fast.enable = true;   # server-nike only (needs the second GPU)
#
# One llama-server process on GPU1: Qwen4-35B UD-IQ4_XS with the MTP head
# on and llama.cpp's MoE cache holding the working experts in VRAM while
# the rest stay in system RAM. Measured on server-nike 2026-12-27: 64 tok/s
# with MTP off, 112 tok/s with it on (81% draft acceptance), measured at a 32K prompt —
# ~12x NemoChonk's 9.4 tok/s decode, at a documented quality tradeoff (GPQA -3.6,
# LiveCodeBench -17, agentic weaker vs NemoChonk; see the 08-l-warrant-
# officer rank comments in services/litellm-proxy.nix).
#
# Unlike Strata this engine has no idle unload: it holds its card and
# ~30 GB of RAM permanently. Unsloth Studio therefore cannot load its own
# model on this host while the fast lane runs — stop this unit first.
{
  config,
  lib,
  pkgs,
  ...
}:
with lib;
let
  cfg = config.qwen4-fast;
in
{
  options.qwen4-fast = {
    enable = mkEnableOption ''
      the Qwen4-35B-A3B fast lane (llama.cpp MTP + MoE cache on the second
      GPU, OpenAI-compatible API). Serves the 08-l-warrant-officer rank via
      the LiteLLM proxy. Requires the qwen4-35b-a3b GGUF (unsloth
      UD-IQ4_XS) at `modelFile` — the download script and hash pins live in
      the qwen4-35b-mtp repo (packages/qwen4-fast/default.nix documents
      them); ~32 GB of free RAM beyond the pinned Strata arena.
    '';

    port = mkOption {
      type = types.port;
      default = 8082;
      description = ''
        Port of the fast-lane API. Same port the retired strata-2 used;
        the firewall rule and the proxy's warrant-officer row already
        point here.
      '';
    };

    modelFile = mkOption {
      type = types.str;
      description = ''
        Absolute path of the model's first GGUF shard (the -00001-of-00002
        file; the server finds its siblings beside it). The n-gram table
        shard and the model shard are sha256-pinned in the qwen4-35b-mtp
        repo — verify after any download.
      '';
      example = "/home/nicky/.local/share/Strata-data/models/qwen4-iq4_xs/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf";
    };

    mmprojFile = mkOption {
      type = types.str;
      description = ''
        Absolute path of the vision projector (unsloth mmproj-F16 for the
        same pinned revision as the model; sha256 3805de49…, the same pin
        Strata's qwen4_family carries). Loaded with --mmproj; costs ~0.9 GB
        of VRAM, taken out of the MoE cache budget below.
      '';
      example = "/home/nicky/.local/share/Strata-data/models/qwen4-iq4_xs/mmproj-F16.gguf";
    };

    moeCacheMib = mkOption {
      type = types.ints.positive;
      default = 3900;
      description = ''
        VRAM (MiB) for llama.cpp's MoE expert cache on the card. The 256K
        reference preset assumes 5,200 MiB on a headless card with 11,962
        MiB free; the KDE desktop on GPU1 (~691 MiB) and the vision
        projector (~0.9 GB) come out of that, which lands at ~3,900 MiB —
        the value measured stable on server-nike. Raise it on a headless
        card without vision; drop it if the first request OOMs.
      '';
    };
  };

  config = mkIf cfg.enable {
    systemd.user.services.qwen4-fast = {
      Unit = {
        Description = "Qwen4-35B-A3B fast lane (llama.cpp MTP + MoE cache, GPU1; the proxy's warrant officer)";
        After = [ "network-online.target" ];
        StartLimitIntervalSec = 0;
      };
      Install.WantedBy = [ "default.target" ];
      Service = {
        Type = "simple";
        # Same resource envelope as the inference siblings: yield to the
        # desktop, cap restarts never, and let cudaHostRegister pin its
        # ~20 GB expert arena (RLIMIT_MEMLOCK, like Strata).
        Slice = "ai.slice";
        Nice = 10;
        IOSchedulingClass = "best-effort";
        IOSchedulingPriority = 7;
        LimitMEMLOCK = "infinity";
        Restart = "on-failure";
        RestartSec = "10s";
        Environment = [ "CUDA_VISIBLE_DEVICES=1" ]; # GPU1; GPU0 is NemoChonk
        # Flags = the qwen4-35b-mtp 256k preset (q4_0 KV — a quantized
        # cache is what makes 256K fit the card — ubatch 4096, MTP n-max 2)
        # sized for the desktop + vision projector on the card. --jinja for
        # the embedded chat template; --fit off so a sizing mistake fails
        # loudly instead of silently shrinking; sampling per Qwen's card;
        # --mmproj for the vision lane.
        ExecStart =
          "${pkgs.callPackage ./default.nix { }}/bin/qwen4-fast-server "
          + lib.concatStringsSep " " [
            "-m ${cfg.modelFile}"
            "--mmproj ${cfg.mmprojFile}"
            "-a qwen4-35b-a3b"
            "-ngl 99"
            "-fa on"
            "-c 262144"
            "-ctk q4_0"
            "-ctv q4_0"
            "-ub 4096"
            "--parallel 1"
            "--fit off"
            "--jinja"
            "--spec-type draft-mtp"
            "--spec-draft-n-max 2"
            "--metrics"
            "-bs"
            "-t 8"
            "-cmoe"
            "-lm none"
            "--moe-cache-mib ${toString cfg.moeCacheMib}"
            "--moe-cache-cpu-share 0"
            "--temp 1.0"
            "--top-p 0.95"
            "--top-k 20"
            "--min-p 0"
            "--host 0.0.0.0"
            "--port ${toString cfg.port}"
          ];
      };
    };
  };
}
