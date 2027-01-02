# AI Ranks — Belgian Air Component

Rank titles are in English, using the Belgian Air Component (Luchtcomponent / Force aérienne) structure. The complete hierarchy provides room for many models to be slotted in without saturation.

**A rank name is a pure abstraction over the models currently holding the slot.** Its form is `<rank-number>-<l|r>-<rank>[-v]`: the two-digit number is the slot's position in the ladder from 1 (`soldat`) to 19 (`General`) and stays fixed when a slot is filled or emptied; `l` marks a local model (weights run on the fleet: Strata, Studio) and `r` marks a remote model (paid API: Z.ai, Kimi, DeepSeek, CheaperInference); the only permitted suffix is the *feature* suffix `-v` for the vision-capable slot, which keeps the parent's number and letter. It never contains a model name, provider name, or backend implementation detail (dense/sparse, quant, engine). An empty slot keeps its number: a reserved rank has no proxy name until a model occupies it, and the name then takes that slot's number and locality class. **Multiple models may share one rank** (docs/ai-ranks.md is the source of truth; the proxy lists them as multiple deployments under a single model name).

**The ladder covers every model of every ranked provider** — Z.ai Coding Plan, Kimi Code (legacy **Allegretto** plan), DeepSeek API — plus the local models (NemoChonk on Strata :8080, the resident Strata model since 2026-12-25 kept behind the legacy `swift-1.5-*` ids the proxy sends, and Qwen4-35B-A3B in the server-nike fast lane on llama.cpp :8082 since 2026-12-27; Nemotron on Studio is the 04 fallback). The CheaperInference reseller catalogue (OpenAI/Anthropic) stays *outside* the ladder: the explicit pay-as-you-go pool, escalated by explicit selection, promoted to a general-officer rank only when a model moves into standing use.

Research date: 2026-11-21; updated 2026-12-16 when Hetzner Inference was removed from the ladder. Sources: Kimi Code docs (`kimi.com/code/docs/en/kimi-code/models`, `.../membership`) plus the live `GET /coding/v1/models` metadata, Z.ai docs (GLM-5.3, GLM-5.3-Flash/FlashX, and the devpack model-switching pages), DeepSeek API docs (`api-docs.deepseek.com` models & pricing, `GET /v1/models`), hermes-agent #18990 / PR #18999 (third-party pixel tests against the Kimi coding endpoint, 2026-09/11), plus the repo's own pixel-color verification notes.

> **Host status (2026-12-22): laptop-p16 is in repair and offline.** Its
> Strata peer rows in `services/litellm-proxy.nix` are commented out (only
> server-nike's loopback rows are active), the direct `strata-p16` provider is
> emitted only on laptop-p16 itself (`users/opencode.nix`), and the
> `http://laptop-p16:5000/` Nix cache substituter is commented out in
> `roles/nix.nix`. Laptop-p16's own config is left as is; restore those uses
> when the host returns.

## Ranking rules

1. **Capability decides the slot.** Size bands are approximate and written for dense models; MoE models are slotted by capability (active params + knowledge capacity), not total params.
2. **A rank name holds one locality class, and fallbacks never cross the local/remote boundary.** The `l`/`r` letter states where the weights run; every deployment under one name and every fallback edge stays inside that class. Intra-name order (proxy `litellm_params.order`, lowest first) runs **subscription quota → pay-per-token API** inside an `-r-` name and **primary local engine → fallback local engine** inside an `-l-` name. If a rank ever has both local and remote candidates, it gets two names (same number, `-l-` and `-r-`) and the caller selects the class explicitly.
3. **Every model of a ranked provider holds a slot**, including variants we deliberately do not deploy (high-speed twins, legacy auto-routed aliases): they are mapped to the slot of their standard twin so the ladder stays complete, and are excluded from deployments by the high-speed policy (below).
4. **Each ranked model also has one explicit proxy name**, spelled exactly like the upstream id (`k3.1-pro`, `glm-5.3-flash`, `deepseek-flash`, ...) for callers that want the model itself rather than a rank. An explicit id is not a rank and carries no rank number, locality letter, or `-v` suffix. A name never hides a cost class: the plan `glm-5.3` draws subscription quota, the cash twin `glm-5.3-payg` draws per-token billing.
5. **Paid ranks are explicit selections** — no cross-rank fallback in or out (silent cost escalation is worse than a visible error). The auto cascade stays inside the free local stack.
6. **Vision lives on `-v` slots.** Plain ranks are text-only by contract even when their model is multimodal; every deployment behind a `-v` name is itself image-capable (verified where marked, provider-spec where marked TODO). A `-v` name keeps its parent rank's number and locality letter.

## Enlisted (OR-1 to OR-4)

| # | NATO | Rank name | Model | Source | Purpose |
|---|---|---|---|---|---|
| 1 | OR-1 | **Private** (soldat) | | | Sub-1B models. Space for tiny executors later. |
| 2 | OR-2 | **Corporal** | | | 1–3B models. Space for smaller executors. |
| 3 | OR-3 | **Corporal Chief** | | | 3–5B models. |
| 4 | OR-4 | **04-l-sergeant** | `swift-1.5-iq3_s` (server-nike) / `swift-1.5-iq3_xxs` (laptop-p16) · `unsloth/NVIDIA-Nemotron-3.5-Bolt-E4B-GGUF` (fallback) | Strata / NemoChonk (local, :8080) + Unsloth Studio | Legacy low-effort mechanical rank (NemoChonk at `reasoning_effort: low`, `temperature: 0.1`); gateway utility/fallback rank, no longer a project-agent default since the Qwen4 fast lane took over 08. Studio Nemotron answers only when Strata is absent. Falls back to `08-l-warrant-officer`. |

## Warrant Officers (OR-5 to OR-9)

| # | NATO | Rank name | Model | Source | Purpose |
|---|---|---|---|---|---|
| 5 | OR-5 | **First Sergeant** | | | 5–10B models. |
| 6 | OR-6 | **First Sergeant Chief** | | | 10–15B models. |
| 7 | OR-7 | **First Sergeant Major** | | | 15–20B models. |
| 8 | OR-8 | **08-l-warrant-officer** | `qwen4-35b-a3b` (Qwen4-35B-A3B UD-IQ4_XS, llama.cpp MTP+MoE cache, server-nike GPU1 :8082, since 2026-12-27) | Fast local lane (llama-server) | **Default model and fast workhorse.** 112 tok/s MTP on / 64 off (measured at 32K; raw decode ~12x NemoChonk's 9.4 tok/s decode), 262144 served window, multimodal text/image/video reported by the model card and live `/props` via `--mmproj` (vision validation noted below). Quality tradeoff vs NemoChonk on this box (GPQA -3.6, LiveCodeBench -17, agentic weaker) — right for mechanical/formatting/drafting/prose/fix loops, wrong for deep reasoning or language-accuracy judgment. The vision slot is `08-l-warrant-officer-v` (same deployment). |
| 9 | OR-9 | **Chief Warrant Officer** | | | Reserved. |

## Junior Officers (OF-1a to OF-2)

| # | NATO | Rank name | Model | Source | Purpose |
|---|---|---|---|---|---|
| 10 | OF-1a | **10-l-second-lieutenant** | `swift-1.5-iq3_s` (nike) / `swift-1.5-iq3_xxs` (p16) | Strata / NemoChonk (local, :8080) | Legacy low-effort language/judgment rank (the resident NemoChonk GSQ-RCO 95B MoE, `reasoning_effort: low`); gateway utility/fallback rank, not a project-agent default now that language-accuracy judgment seats on 11-l-lieutenant and prose style on 08-l-warrant-officer. |
| 11 | OF-1b | **11-l-lieutenant** | `swift-1.5-iq3_s` (server-nike) / `swift-1.5-iq3_xxs` (laptop-p16) | Strata / NemoChonk (local, :8080) | **Deep-reasoning rank.** NemoChonk-Nano-95B-A7B (95.2B total / 6.7B active MoE, 1M native context, 49 languages, text+image; AA Intelligence Index 35.6 max vs Qwen4 24.7 xhigh; stronger on hard science/math, Terminal-Bench 32.8 vs 21.2, FrontierCode 28.2 vs 16.1, HLE-Diamond 24.6 vs 11.1, CritPt Hard 40 vs 13.5). 262144 served window (`--max-context 262144`, live `n_ctx 262144`; native 1M not served here). Runs `reasoning_effort: low` since 2026-12-26 (probe: identical answers at every level, ~half the thinking of the old high default); depth on demand via per-request `reasoning_effort` or paid ranks. Natively multimodal; the vision slot is `11-l-lieutenant-v`. |
| 12 | OF-2 | **12-r-captain** | `deepseek-flash` (DeepSeek-V4.1-Flash-1017) | DeepSeek API (pay-per-token) | Cheapest paid coder above the free stack: 1M ctx, 384K out, image input, fastest in the pool. Vision slot: `12-r-captain-v`. $0.15/$0.60 off-peak. |

## Senior Officers (OF-3 to OF-5)

| # | NATO | Rank name | Model | Source | Purpose |
|---|---|---|---|---|---|
| 13 | OF-3 | **13-r-captain-commandant** | `glm-5-turbo` → `deepseek-v4-pro` | Z.ai Coding Plan → DeepSeek API | The mid paid coders, subscription first. `glm-5-turbo`: plan quota, 200K ctx, the GLM-5-generation turbo. `deepseek-v4-pro` (V4-Pro-0813): 1.6T params, hardest reasoning, best agentic knowledge, $0.66/$1.98 off-peak. Both text-only — no `-v` slot. |
| 14 | OF-4 | **14-r-major** | `kimi-for-coding` (K2.8) → `glm-5.3-flash` → `deepseek-v4-pro` | Kimi → Z.ai → DeepSeek | Strong, not frontier. Order 1 `kimi-for-coding`: K2.8 Preview, performance close to K3, 1M. Order 2 `glm-5.3-flash`: native multimodal MoE (18B active), 1M, **3× the quota of glm-5.3** — a clear tier below it, hence 14-r-major and not 15-r-lieutenant-colonel. Order 3 `deepseek-v4-pro` (pay-per-token twin). Vision slot: `14-r-major-v` = `kimi-for-coding` (order 1 — image-capable per the docs and the live endpoint metadata, see Vision verification) → `glm-5.3-flash` (order 2, the 3×-quota fallback). |
| 15 | OF-5 | **15-r-lieutenant-colonel** | `glm-5.3` → `k3` → `k3-256k` | Z.ai → Kimi | The frontier tier, all subscription. `glm-5.3`: dense flagship, 1M, text-only, SWE-bench Verified 95.4. `k3`: 2.8T / 104B active, 1M on Allegretto, natively multimodal, ties GLM-5.3 on the Intelligence Index (SWE-bench 93.4). `k3-256k`: same model, 262K window, ~half the quota. |
| 15 | OF-5 | **15-r-lieutenant-colonel-v** | `k3` → `k3-256k` | Kimi | The rank's image-capable deployments (model table: image+video for k3, image only for k3-256k; live `GET /coding/v1/models` confirms `supports_image_in: true`, third-party pixel tests answered correctly — see Vision verification). `glm-5.3` is absent — text-only model. |

## General Officers (OF-6 to OF-9)

| # | NATO | Rank name | Model | Source | Purpose |
|---|---|---|---|---|---|
| 16 | OF-6 | **16-r-brigadier-general** | `k3.1-pro` | Kimi (Allegretto) | The strongest model in the stack: 3T-class flagship, 1M context (Allegretto's 1M tier), **thinking-only** — requests with thinking disabled are rejected; the proxy carries `reasoning_effort: high`, though that pin is currently dropped before it leaves the proxy — see "Reasoning effort and thinking budget". Vision slot: `16-r-brigadier-general-v` (model table: image+video; live pixel test 2026-11-17 answered correctly — see Vision verification). |
| 16 | OF-6 | **16-r-brigadier-general-v** | `k3.1-pro` | Kimi | The `-v` sibling of 16-r-brigadier-general. |
| 17 | OF-7 | **Major General** (reserved) | | | Reserved: paid model promoted to standing use. |
| 18 | OF-8 | **Lieutenant General** (reserved) | | | Reserved: paid model promoted to standing use. |
| 19 | OF-9 | **General** (reserved) | | | Reserved: paid model promoted to standing use. |

## Complete model → rank mapping

Every model id served by the four ranked providers, mapped to its rank. "Deployed" = wired in `services/litellm-proxy.nix`; "documented" = mapped to a rank but not deployed (high-speed policy or legacy alias).

### Z.ai Coding Plan (`https://api.z.ai/api/coding/paas/v4`, subscription)

| Model ID | Rank | Deployed | Notes |
|---|---|---|---|
| `glm-5.3` | 15-r-lieutenant-colonel (OF-5) | yes | Dense 92-layer flagship, 1M ctx, 128K (131,072) out, text-only. **Reasoning always on** — `thinking: disabled` requests are rejected; `reasoning_effort` low/high/max, default max (Z.ai recommends `max` for agent work). Credit mult 6.9/1.7/24. Off-peak (weekends + Mon–Fri 06:00–10:00 UTC) at 50% credits. |
| `glm-5.3-highspeed` | 15-r-lieutenant-colonel (OF-5) | no | Same model on faster GPU. Not deployed per the high-speed policy (same output, same quota class). |
| `glm-5.3-flash` | **14-r-major (OF-4)** — a tier below `glm-5.3` | yes | Sparse MoE (320B total / 18B active), **native multimodal** — the first GLM with video/image/text/file input, 1M ctx, 128K out, 3× the quota of `glm-5.3`, cheaper credits (2.3/0.56/8). Reasoning always on; Z.ai recommends `reasoning_effort: max`. |
| `glm-5-turbo` | 13-r-captain-commandant (OF-3) | yes | GLM-5-generation turbo, 200K ctx, 131K out, text-only. |
| `glm-5.2` | 15-r-lieutenant-colonel (OF-5) | no (alias) | Auto-routed to `glm-5.3` on the plan; consumes GLM-5.3 credits. Serves the same deployment, so it holds the same rank without its own proxy entry. |
| `glm-5.2-highspeed` | 15-r-lieutenant-colonel (OF-5) | no (alias) | High-speed twin of the `glm-5.2` alias. |
| `glm-5.1` | 15-r-lieutenant-colonel (OF-5) | no (alias) | Auto-routed to `glm-5.3`; same credits. |
| `glm-4.7` | 14-r-major (OF-4) | no (alias) | Auto-routed to `glm-5.3-flash` on the plan; consumes flash credits. |
| `glm-5.3-flashx` | 14-r-major (OF-4) | no | Pay-per-token Standard API only (officially not on the Coding Plan). Same model, faster serving. |
| `glm-5.3-flashx-legal` | 14-r-major (OF-4) | no | Specialized (legal) twin of `glm-5.3-flash`; Standard API only. Not needed for agent work. |

### Kimi Code — legacy Allegretto plan (`https://api.kimi.com/coding/v1`, subscription)

Allegretto is a **legacy** plan (the new ladders are Plus/Pro/Max/Ultra). On Allegretto: Kimi Code is entitled, `k3.1-pro` and `k3` get **1M context** (the 1M tier unlocks at Allegretto), and every HighSpeed id is available.

| Model ID | Rank | Deployed | Notes |
|---|---|---|---|
| `k3.1-pro` | 16-r-brigadier-general (OF-6) | yes | 3T-class flagship, thinking-only (`reasoning_effort` low/high/max, default high, cannot be disabled), 1M. Image+video input (model table; live pixel test 2026-11-17 answered correctly). |
| `k3.1-pro-highspeed` | 16-r-brigadier-general (OF-6) | no | Same model, ~2–3× speed, ~2× quota. Not deployed per the high-speed policy. |
| `k3` | 15-r-lieutenant-colonel (OF-5) | yes | 2.8T params / 104B active, natively multimodal (MoonViT-V2), 1M on Allegretto. Image+video input (model table; live pixel tests 2026-09 answered correctly). |
| `k3-256k` | 15-r-lieutenant-colonel (OF-5) | yes | Same model, 262K window, ~½ the quota of `k3`. Image-only input (model table; live `GET /coding/v1/models`: `supports_image_in: true`). |
| `kimi-for-coding` | 14-r-major (OF-4) | yes | K2.8 Preview — performance close to K3, 1M. `reasoning_effort` default `max`. Image+video input (model table; live `GET /coding/v1/models`: `supports_image_in: true`; third-party pixel tests answered correctly — the earlier "endpoint does not decode" finding is superseded, see Vision verification). |
| `kimi-for-coding-highspeed` | 14-r-major (OF-4) | no | K2.7 Code HighSpeed: same coding ability, ~5–6× speed, ~3× quota, 262K. Not deployed per the high-speed policy. |

### DeepSeek API (`https://api.deepseek.com`, pay-per-token)

Official pricing page (2026-11-21): both models 1M ctx / 384K (393,216) out; peak hours Mon–Fri 01:00–04:00 + 06:00–10:00 UTC **excluding Chinese public holidays**; concurrency 2,500/500.

| Model ID | Rank | Deployed | Notes |
|---|---|---|---|
| `deepseek-flash` (serves DeepSeek-V4.1-Flash-1017) | 12-r-captain (OF-2) | yes | 1M ctx, 384K (393,216) out, image input, thinking + non-thinking (default thinking), $0.15/$0.60 off-peak. Legacy ids `deepseek-v4-flash` / `deepseek-v4-flash-vision-exp` route here and bill Flash prices. Vision slot: `12-r-captain-v`. |
| `deepseek-v4-pro` (serves DeepSeek-V4-Pro-0813) | 13-r-captain-commandant (OF-3), also a 14-r-major order-3 deployment | yes | 1.6T params, 1M ctx, 384K (393,216) out, text-only, hardest reasoning / best agentic knowledge, $0.66/$1.98 off-peak. |

### Hetzner Inference (removed 2026-12-16)

Hetzner ended the free Inference experiment and removed the Qwen models on
2026-12-08. Hetzner was removed from the ladder, the proxy and the client
configs on 2026-12-16. The old secret entry stays in `secrets/opencode-keys.env.age`
until a new paid Inference Token exists.

### Local models (Unsloth Studio, Strata, Qwen4 fast lane)

| Model | Rank | Purpose |
|---|---|---|
| `nemochonk-gsq-rco-iq3_s` (NemoChonk-Nano-95B-A7B-Preview, GSQ-RCO-IQ3_S, via Strata on **server-nike** GPU0 :8080, 2026-12-25; laptop-p16 peer rows commented out while in repair) | 04-l-sergeant (OR-4) order 1, 10-l-second-lieutenant (OF-1a), 11-l-lieutenant (OF-1b) / 11-l-lieutenant-v | **Deep local engine.** NemoChonk-Nano-95B-A7B is Mistral 5 Nano: 95.2B total / 6.7B active MoE, 1M-token context natively, text+image (Pixtral vision tower), ~49 languages, tunable reasoning effort. Local measured on server-nike 2026-12-26: prefill 557 tok/s, decode 9.4 tok/s (hybrid placement, ~21% expert tiles in VRAM), 262144 served window, IQ3_S quant. External evidence agrees on the shape: frontier-class intelligence in a sparse package (Artificial Analysis Intelligence Index v5.0.2 35.6 at max effort vs 24.7 for Qwen4-35B-A3B at xhigh; AA Coding Agent Index 31.1), strongest on hard reasoning/science/math and adversarial work; like all LLMs it can hallucinate and Mistral warns it is not for medical diagnosis/legal advice or high-stakes decisions without human review. |
| `qwen4-35b-a3b` (Qwen4-35B-A3B UD-IQ4_XS, llama.cpp qwen4-rtx3060 fork with MTP speculative decoding + MoE expert cache, **server-nike** GPU1 :8082, 2026-12-27) | 08-l-warrant-officer (OR-8) / 08-l-warrant-officer-v | **Fast local lane (`qwen4-fast`).** Qwen4-35B-A3B (external model card): 35B total / ~3B active MoE plus a ~20B n-gram embedding table and a ~2B MTP head, native 1M context (hybrid GatedDeltaNet/linear attention), text+image+video, reasoning effort off/low/high/xhigh. Local measured 2026-12-27: 64 tok/s MTP off, 112 tok/s MTP on (81% draft acceptance) at 32K; 262144 served window (`-c 262144 -ctk q4_0 -ctv q4_0`, `--mmproj` vision) — ~12x NemoChonk's decode. Quality tradeoff vs NemoChonk on this box (2026-12-27 paired IQ3_S vs UD-IQ4_XS probe): GPQA -3.6, LiveCodeBench -17, agentic (Terminal-Bench, DeepSWE) clearly weaker. External notes: strong long-horizon agentic/long-document/front-end/3D/game workflow model for its size (DeepSWE 61.8, NL2Repo 51.7, MMMU-Pro 76%), but weak static knowledge/hard science (GPQA 86.9, HLE-Diamond 11.1%, AA-Omniscience 18.9%, CritPt Hard 13.5%, Terminal-Bench-Science 5.2%), verbose per task (AA reports 279k output tokens/task), and independent reviewers note weak multilingual/creative naming and care needed at low reasoning effort (more failed turns/retries). Right for quick mechanical/formatting/drafting/prose/fix loops; wrong for deep reasoning, formal/math/science audits, or language-accuracy judgment. |
| `swift-1.5-iq3_s` / `swift-1.5-iq3_xxs` (legacy rank ids) | the Strata rows (04/10/11) | What the proxy rows still SEND to Strata. Neither is a Strata catalog id, so the resident NemoChonk engine answers them regardless. |
| `unsloth/NVIDIA-Nemotron-3.5-Bolt-E4B-GGUF` (Unsloth Studio) | 04-l-sergeant (OR-4) fallback | Answers only when the Strata engine is absent; it costs a model load. |

**Two engines on server-nike (2026-12-27).** GPU0 runs the Strata/NemoChonk engine (:8080) serving 04/10/11 plus `11-l-lieutenant-v` (only 11 has a `-v` sibling); GPU1 runs `qwen4-fast` (:8082, llama.cpp MTP + MoE cache) serving **08-l-warrant-officer** and its `-v` sibling. The 2026-12-26 two-NemoChonk layout (strata-2) is retired: `strata.second` still targets :8082, so stop `qwen4-fast` before re-enabling it. Because the two ports now serve different models, no rank twins across the two engines; each rank names its engine. Both engines are single-slot (`max_parallel_requests: 1`) and both advertise 262144. `qwen4-fast` has no idle unload and holds GPU1 + ~30 GB RAM permanently, so Unsloth Studio cannot load its own model on this host while it runs.

**Capability summary (why the split).** NemoChonk is the smarter model (frontier-class reasoning, hard science/math, adversarial analysis, translation across ~49 languages, much stronger agentic coding: Terminal-Bench 32.8 vs 21.2, FrontierCode 28.2 vs 16.1, HLE-Diamond 24.6 vs 11.1, CritPt Hard 40.0 vs 13.5, AA Intelligence Index 35.6 vs 24.7) but slow locally (9.4 tok/s). Qwen4-35B-A3B is the fast lane: an efficient long-context/agentic-workflow model with strong token efficiency claims, multimodal text/image/video and a 1M native window (256K served here), raw local decode is ~12x NemoChonk's (112 vs 9.4 tok/s; both numbers measured on server-nike), but with a documented quality drop on GPQA/LiveCodeBench/agentic work and hard science; AA additionally measured it as verbose (279k output tokens per Index task) and slow per task, and a hands-on comparison flagged weaker multilingual/creative naming. Therefore project agents follow the two-model split: `08-l-warrant-officer[-v]` (Qwen4) for mechanical/formatting/fix/volume/drafting/prose-style/vision-check work; `11-l-lieutenant[-v]` (NemoChonk) for deep reasoning, formal/math/proof, adversarial and domain-critical audits, model builders, synthesis and language-accuracy judgment.

**One quant on both hosts.** Until 2026-12-25 the hosts split the Swift
Qwen3.8-Flash-Next quants: `server-nike` served
`Swift-Qwen3.8-Flash-Next-GSQ-RCO-IQ3_S` (46.84 GiB expert arena; KLD 0.144674
against Swift BF16) behind a 48 GiB hugepage pool, `laptop-p16` served
`...-IQ3_XXS` (39.97 GiB arena; KLD 0.240139) behind 44 GiB, because an IQ3_S
run there would have read experts from the file (3.6 tok/s measured, against
67-70 tok/s when covered). The served Strata model is now Mistral 5
NemoChonk-Nano-95B-A7B-Preview (GSQ-RCO-IQ3_S) on both hosts: NemoChonk places
its experts itself and pins the host tier with cudaHostAlloc, not MAP_HUGETLB,
so neither host reserves a hugepage pool any more (`vm.nr_hugepages = 0` on
both; hosts/laptop-p16/cachyos keeps the sysctl file at zero too). Measured on
server-nike 2026-12-26: prefill 557 tok/s, decode 9.4 tok/s (hybrid placement,
about 21% of the expert tiles in VRAM). The Swift measurements above are
history of the retired deployment.

## Reasoning effort and thinking budget (Strata)

> 2026-12-26: the GPQA dial numbers below marked "Swift" are from the retired
> Swift 1.5 deployment. The dial was re-measured on the RESIDENT NemoChonk
> the same day, live against `127.0.0.1:8080` (GSQ-RCO-IQ3_S, the card's
> sampling temperature 1.0 / top_p 1.0 / min_p 0.005): 8 questions with
> calculator-verified answers (easy arithmetic, formula recall,
> inclusion-exclusion counting, divisor counting of 12!, the 1/7 conditional
> probability intuition trap, modular arithmetic counting, constrained sums)
> x low/high/max x 1-2 samples. Result: **36/36 correct at every level** —
> on anything the model can do, all three levels answer identically, while
> thinking scales ~1x/1.8x/2.6x (low/high/max, median 33/58/85 words). At
> the measured 9.4 tok/s decode, deeper effort on solvable tasks is pure
> latency. Public evidence points the same way for hard tasks: Mistral
> publishes benchmark numbers at max only (no high comparison), the one
> systematic third-party study found max generates 2.3x high's tokens
> (kaitchup.substack.com, 2026-12-23, accuracy table paywalled), and the
> community reports max running away on long tasks (HF discussion #78). The
> per-rank pins below were re-derived from this evidence on 2026-12-26.

Strata accepts `reasoning_effort` on `POST /v1/chat/completions` (and inside
`chat_template_kwargs`). On the resident NemoChonk the spelling passes through
to the model template (pinned v0.2.49: `engine/src/nemochonk/nc_tekken.hpp` —
`xhigh` is rewritten to `max`, `none` emits an empty `[THINK][/THINK]` block;
`nc_http_server.hpp` — engine-side default `low`). The serve layer
(`terminal/serve/server.py`) sets the deployment default from the run config's
`reasoning_effort`, **high when the config pins nothing** — our run.json pins
nothing, so that was the pre-2026-12-26 effective default — and a request's
own value wins. The levels the model knows: `low` / `high` / `max` (no
`medium`; thinking cannot be turned off, only emptied with `none`).

(Swift 1.5 history, for the record: its template mapped `high`/`xhigh`/`max`
all to `xhigh` and defaulted to `xhigh` — so an unpinned Swift deployment
already thought at the deepest level. That is why every local row carries an
explicit pin instead of trusting the default.)

The proxy pins the level **per rank**, because the rank is the unit that
declares what kind of work it does; the host and the agent are not.

| Rank | Level | Why |
|---|---|---|
| 04-l-sergeant (OR-4) | `low` **on the Strata rows only** | Legacy low-effort utility/fallback rank (NemoChonk, ~9.4 tok/s; Studio Nemotron order 2 carries no effort key). No project agent uses it as an agent default since 08-l-warrant-officer became the Qwen4 fast lane; the probe shows the level costs nothing measurable on solvable tasks. |
| 08-l-warrant-officer (OR-8) and `-v` | `low` **on the Qwen4 fast-lane rows** | Fast lane: the level is a latency dial; Qwen4's card warns that lowering reasoning effort can increase failed turns/retries on multi-turn agentic work, which is another reason only mechanical/volume work is seated on this rank and deep judgment stays on 11-l-lieutenant. |
| 10-l-second-lieutenant (OF-1a) | `low` **on the Strata rows** | Legacy language/fallback rank on NemoChonk (not the Qwen4 08 rank); the 2026-12-26 probe shows the level costs nothing measurable on solvable tasks. |
| 11-l-lieutenant (OF-1b) and `-v` | `low` **on the Strata rows** | Deep rank (NemoChonk). Probe shows identical answers at every level; the unmapped engine default `high` paid ~2x thinking latency per request for no measured gain on workaday traffic. Depth stays reachable: a request may send its own `reasoning_effort` (the request wins), and the remote ranks carry the deep-reasoning slots. |

The dial, measured 2026-12-26 on the resident NemoChonk (thinking words per
answer, median over 8 samples per level): `low` 33 · `high` 58 (~1.8×) ·
`max` 85 (~2.6×) — with **zero measured answer difference** (36/36 correct at
every level, including the 1/7 conditional-probability trap). For history,
the Swift 1.5 card measured the same kind of dial differently (GPQA-D / mean
thinking tokens): `xhigh` 89.60 / 7,823 · `low` 84.75 / 2,645 — a 2.96×
reduction for 4.85 GPQA points. That trade died with Swift; on NemoChonk no
question in the probe could tell the levels apart. What survives from Swift:
`low` was chosen over `medium` for quality there (84.75 vs 83.74 GPQA at 162
more tokens), and NemoChonk's surface doesn't even expose `medium`.

Measure the dial per host with one request: Strata streams
`delta.reasoning_content`, so the thinking-token count moves visibly. If it does
not move, the allowlist is missing (see the `drop_params` trap below) — that
applies to the level only, not the budget.

04-l-sergeant also pins `temperature: 0.1` for deterministic execution. The Swift
card's thinking recipe is `temperature 1.0`, so this is a deliberate deviation,
not the card's value — changing sampling is a separate experiment from changing
effort, and it is not bundled here.

Two constraints on the **hard ceiling** (`reasoning_budget_tokens`; Strata reads
it from the request body and the request value wins over the config default —
`serve/server.py: "the request's own reasoning_budget_tokens wins"`; a
non-integer raises). It is **enforced**: when thinking reaches the cap the
server closes it with a short wrap-up line, and that counts towards output
tokens.

| Rank | Ceiling | Why |
|---|---|---|
| 04-l-sergeant (OR-4) | **4,096** | Legacy utility-rank ceiling (inherited Swift-era 1.55× `low` mean); catches runaways, not normal work |
| 08-l-warrant-officer (OR-8), `-v` | **8,192** | fast Qwen4 lane ceiling: catches runaway thinking at temp 1.0; the level is a latency dial, not a quality boost on simple work |
| 10-l-second-lieutenant (OF-1a) | **8,192** | legacy NemoChonk low-effort fallback ceiling; far above the measured low-effort mean, catches runaways |
| 11-l-lieutenant (OF-1b), `-v` | **8,192** | pinned `low` since 2026-12-26, the cap only catches temp-1.0 runaway loops (orders of magnitude above the measured low-effort thinking); a caller can still send its own |

1. It is **per request, not per task** — a 20-turn session can spend 20× the
   ceiling. It bounds per-turn latency, not task cost.
2. **`drop_params: true` silently eats the LEVEL.** LiteLLM gates
   `reasoning_effort` per model; for an id it does not know
   (`swift-1.5-iq3_xxs`) it removes the parameter with no error and no warning.
   Every local row therefore lists
   `allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]`.
   **Only the level needs the allowlist.** `reasoning_budget_tokens` is not an
   OpenAI parameter, so LiteLLM routes it into `extra_body` through
   `add_provider_specific_params_to_optional_params` (upstream LiteLLM 1.86.0 `utils.py`, lines 4816-4846),
   gated only by `additional_drop_params` — it survives without any allowlist
   entry. It is listed there anyway, which is harmless and keeps the row
   self-describing. Verified against the pinned LiteLLM 1.86.0: with
   `drop_params=True` and no allowlist, `get_optional_params` returns
   `{'temperature': 0.1, 'stream': False, 'extra_body': {}}` — the level is
   gone; with the allowlist it returns
   `{'reasoning_effort': 'low', 'extra_body': {'reasoning_budget_tokens': 4096}}`.

**Precedence is resolved, and the request wins.** LiteLLM merges the caller's
parameters over the deployment's (`litellm/router.py`: `{**litellm_params, …,
**kwargs}`), so a client that sends `reasoning_effort` overrides the rank's
level, and a client that sends its own `reasoning_budget_tokens` overrides the
row's — Strata lets the request's budget win over its own config
(Strata's `serve/server.py`, pinned engine line 5070). The level is a default; the budget is a ceiling. Do
not assume a rank holds either against a caller that asks for another.

**Eight cloud rows pin `reasoning_effort` and those pins are inert today.**
`14-r-major`, `14-r-major-v`, `15-r-lieutenant-colonel`, `16-r-brigadier-general`,
`16-r-brigadier-general-v`, `k3.1-pro`, `glm-5.3`, `glm-5.3-flash` are all `openai/`
ids with a custom `api_base`, so the same silent drop applies and what reaches
Z.ai and Kimi is their own default. The rows above that say "the proxy pins
`reasoning_effort: high`" describe intent, not effect. Adding the allowlist
would start sending the field to those providers for the first time: probe one
provider before doing it.

**KLD numbers are 512-token measurements.** The GSQ-RCO card measures divergence
on 512-token windows, and only on text sets. Nothing here says how a tier
behaves at the 262,144 tokens this fleet serves.

**Do not set effort per agent on top of a rank.** Agents routed through
`proxy/*` inherit the rank's level; a second `reasoningEffort` in the agent
frontmatter (the pattern `router-escalation` uses on a direct provider) would
create two authorities for one value with unverified precedence. A tier that
needs `none` — `memory-classifier` is the candidate — gets its own rank instead.

**Cache cost of changing effort.** The effort instruction renders at the top of
the first system turn, so a changed level re-reads the prompt from token 3–9
onwards (Strata issue #458). Static per-rank effort never triggers this. Enable
`"effort_position": "end"` (engine 0.1.39+) only if a client switches effort
inside a session.
## Proxy names (LiteLLM model names)

### Rank names (one name per rank and locality class; deployments ordered within the class)

| Rank | Proxy name | Deployments (model @ backend, order) | Context | Notes |
|---|---|---|---|---|
| 04-l-sergeant (OR-4) | `04-l-sergeant` | 1: `swift-1.5-iq3_s` @ Strata/NemoChonk (server-nike :8080; p16 twin commented while in repair) · 2: Nemotron @ Studio | 262144 / 128256 | `temperature: 0.1`, `max_parallel_requests: 1`; order 2 is last resort; fails over to `08-l-warrant-officer`. |
| 08-l-warrant-officer (OR-8) | `08-l-warrant-officer` | `qwen4-35b-a3b` @ qwen4-fast (llama.cpp, server-nike loopback :8082) | 262144 | **default**; fast local lane; MTP + MoE cache; text+image+video; low effort; no cloud deployment |
| 08-l-warrant-officer-v | `08-l-warrant-officer-v` | same deployment as `08-l-warrant-officer` | 262144 | the `-v` slot exposes Qwen4 vision (`--mmproj`, unsloth F16; model card text/image/video). |
| 10-l-second-lieutenant (OF-1a) | `10-l-second-lieutenant` | `swift-1.5-iq3_s` @ Strata/NemoChonk (server-nike :8080; p16 row commented while in repair) | 262144 | legacy local NemoChonk low-effort tier. |
| 11-l-lieutenant (OF-1b) | `11-l-lieutenant` | `swift-1.5-iq3_s` @ Strata/NemoChonk (server-nike :8080; p16 row commented while in repair) | 262144 | deep-reasoning rank; `max_parallel_requests: 1`; 262144 is the window the engine serves (`--max-context`, live `n_ctx`), not the model's native 1M. |
| 11-l-lieutenant-v | `11-l-lieutenant-v` | same deployment as `11-l-lieutenant` | 262144 | the `-v` slot carries vision (verified). |
| 12-r-captain (OF-2) | `12-r-captain` | `deepseek-flash` @ DeepSeek | 1048576 | pay-per-token, explicit; cost-mapped. |
| 12-r-captain-v | `12-r-captain-v` | `deepseek-flash` @ DeepSeek | 1048576 | image input per `GET /v1/models`. |
| 13-r-captain-commandant (OF-3) | `13-r-captain-commandant` | 1: `glm-5-turbo` @ Z.ai · 2: `deepseek-v4-pro` @ DeepSeek | 200000 / 1048576 | subscription first; both text-only (no `-v`). |
| 14-r-major (OF-4) | `14-r-major` | 1: `kimi-for-coding` @ Kimi · 2: `glm-5.3-flash` @ Z.ai · 3: `deepseek-v4-pro` @ DeepSeek | 1048576 / 1000000 / 1048576 | text-only by contract (all three deployments are image-capable; images are addressed to 14-r-major-v); quota-exhausted Kimi falls to Z.ai, then cash. |
| 14-r-major-v | `14-r-major-v` | 1: `kimi-for-coding` @ Kimi · 2: `glm-5.3-flash` @ Z.ai | 1048576 / 1000000 | K2.8 per docs + live endpoint metadata (see Vision verification); glm-5.3-flash is the 3×-quota fallback. |
| 15-r-lieutenant-colonel (OF-5) | `15-r-lieutenant-colonel` | 1: `glm-5.3` @ Z.ai · 2: `k3` @ Kimi · 3: `k3-256k` @ Kimi | 1000000 / 1048576 / 262144 | the pre-call context check drops the 262K row above 262K. |
| 15-r-lieutenant-colonel-v | `15-r-lieutenant-colonel-v` | 1: `k3` @ Kimi · 2: `k3-256k` @ Kimi | 1048576 / 262144 | `glm-5.3` absent (text-only model). |
| 16-r-brigadier-general (OF-6) | `16-r-brigadier-general` | `k3.1-pro` @ Kimi | 1048576 | thinking-only; proxy pins `reasoning_effort: high`. |
| 16-r-brigadier-general-v | `16-r-brigadier-general-v` | `k3.1-pro` @ Kimi | 1048576 | model table image+video; live pixel test 2026-11-17 answered correctly (see Vision verification). |

### Explicit model names (one name per ranked model, spelled like the upstream id)

| Proxy name | Backend | Rank it belongs to |
|---|---|---|
| `k3.1-pro` | Kimi | 16-r-brigadier-general |
| `k3` | Kimi | 15-r-lieutenant-colonel |
| `k3-256k` | Kimi | 15-r-lieutenant-colonel |
| `kimi-for-coding` | Kimi | 14-r-major |
| `glm-5.3` | Z.ai Coding Plan | 15-r-lieutenant-colonel |
| `glm-5.3-flash` | Z.ai Coding Plan | 14-r-major |
| `glm-5-turbo` | Z.ai Coding Plan | 13-r-captain-commandant |
| `deepseek-flash` | DeepSeek API | 12-r-captain |
| `deepseek-v4-pro` | DeepSeek API | 13-r-captain-commandant (and 14-r-major order 3) |

Explicit names are single-deployment: one name = exactly one provider's deployment, no intra-name failover, no cross-rank fallback in or out. Asking for the id means asking for that model on that provider.

**Unranked pay-as-you-go (CheaperInference only; explicit selection).** `deepseek-v4.1-flash`, `gpt-5.6-luna`, `claude-sonnet-5.5`, `claude-opus-5.5`, and `glm-5.3-payg` (the proxy alias of the cash twin of the Coding Plan's `glm-5.3`; upstream id `glm-5.3`, named `-payg` on the proxy so a call site can never mistake per-token billing for subscription quota). `gpt-5.6-sol` and `claude-fable-5` exist in the reseller catalogue as frontier options but have no deployment; add one when a task needs it.

## Vision verification

Every deployment behind a `-v` name (or carrying `attachment = true`) must actually see images:

- **Verified by live endpoint metadata + model cards:** `08-l-warrant-officer` / `08-l-warrant-officer-v` (Qwen4-35B-A3B on llama.cpp :8082, `--mmproj` loaded — live `/props` reports `modalities: {vision: true, video: true}`; Qwen4 card supports text/image/video. Pixel test 2026-12-28 on server-nike: a 32×32 solid-red image in a short prompt answered "Red" correctly through `POST /v1/chat/completions` — the 2026-12-27 "1×1 probe inconclusive" caveat is resolved for small images. Scope limit discovered the same day: a 1024×1024 image at ~48k prompt tokens fails deterministically (llama.cpp mtmd chunk decode, "no KV slot" return, on the qwen4-rtx3060 fork with MTP; see Fallback Strategy) — large images at depth are NOT reliable on this engine and cascade to `11-l-lieutenant-v`), `11-l-lieutenant` / `11-l-lieutenant-v` (NemoChonk on Strata :8080; live `GET :8080/v1/models` reports `input_modalities: [text, image]`, Pixtral vision tower; a 64×64 solid-red image probe answered "Red" correctly — a 1×1 probe was inconclusive for both models; the legacy 10-l-second-lieutenant is text-only by contract despite its model seeing images).
- **Verified by official docs + live endpoint metadata (Kimi K2.8 / K3 / K3.1 Pro line):** `kimi-for-coding` (image+video), `k3` (image+video), `k3-256k` (image only), `k3.1-pro` (image+video). Kimi's model table declares image (+video) input for all of them, the live `GET /coding/v1/models` reports `supports_image_in: true`, and independent third-party pixel tests against this exact endpoint (hermes-agent #18990 / PR #18999, 2026-09 and 2026-11) answered a 1×1 pixel correctly.
  - **Format caveat (Kimi docs):** image parts must be content-array `image_url` entries with a base64 data URL; a public image URL is rejected (400 "unsupported image url").
  - The repo's earlier "Kimi coding endpoint answered black" finding is **superseded**: the image had been embedded as base64 in a plain text string, which the model correctly reported as no image. Sent as a proper `image_url` part, the coding endpoint decodes it. (Kimi also recommends its native APIs for K3.1 Pro — protocol translation through a proxy may vary model behavior.)
  - **TODO(vision-verify, repo-side):** re-run the pixel test THROUGH the proxy on server-nike to confirm LiteLLM's passthrough preserves the image part:

    ```sh
    KEY=$(cat ~/.config/opencode/keys/litellm-proxy.key)
    # 1x1 solid-red PNG, base64-encoded inline (no file needed)
    PNG_B64=$(python3 -c "
    import base64, zlib, struct
    def chunk(t, d):
        c = t + d
        return struct.pack('>I', len(d)) + c + struct.pack('>I', zlib.crc32(c))
    ihdr = struct.pack('>IIBBBBB', 1, 1, 8, 2, 0, 0, 0)
    idat = zlib.compress(b'\x00\xff\x00\x00')
    png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', ihdr) + chunk(b'IDAT', idat) + chunk(b'IEND', b'')
    print(base64.b64encode(png).decode())")
    curl -s http://server-nike:4000/v1/chat/completions \
      -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
      -d "{\"model\":\"k3\",\"max_tokens\":20,\"messages\":[{\"role\":\"user\",\"content\":[
            {\"type\":\"text\",\"text\":\"What color is this image? One word.\"},
            {\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/png;base64,$PNG_B64\"}}
          ]}]}"
    ```

    Expected: `red`. Repeat with `"14-r-major-v"` and `"k3.1-pro"` (via their `-v`/explicit names) to cover the remaining Kimi rows.
- **Provider spec (DeepSeek/Z.ai):** `deepseek-flash` lists `input_modalities: [text, image]` in `GET /v1/models`; GLM-5.3-Flash is Z.ai's documented multimodal line (video/image/text/file input).

No fallback is ever added to a `-v` rank on the strength of an unverified flag: a vision request to an unverified `-v` name is fine (it stays on that one deployment), but auto-cascades only cross verified ranks.

## Pay-as-you-go (unranked)

The CheaperInference pool is the only unranked pool. Accessed by **explicit selection, never auto-fallback**; tiers are **cost-ordered (cheapest first)**, not capability-ordered. It spans from below to above the frontier rank and occupies general-officer slots only when a model is promoted to standing use.

| Tier | Models | Provider | Notes |
|---|---|---|---|
| 1 | `deepseek-v4.1-flash` | CheaperInference | Same model as 12-r-captain's `deepseek-flash`, 56% off list ($0.07/$0.26). |
| 2 | `gpt-5.6-luna` | CheaperInference | 1.1M ctx, OpenAI. $0.08/$0.48 via CI. |
| 2 | `claude-sonnet-5.5` | CheaperInference | Anthropic. $1.67/$8.35 via CI (17% off list). |
| 3 | `claude-opus-5.5` | CheaperInference | Anthropic. $2.60/$13.00 via CI (35% off list). |
| 3 | `glm-5.3-payg` (proxy; direct id `glm-5.3`) | CheaperInference | Per-token twin of the Coding Plan's `glm-5.3`. |
| 4 | `gpt-5.6-sol` · `claude-fable-5` | CheaperInference | OpenAI / Anthropic flagships; no deployment yet. |

## Fallback Strategy

The default model is `08-l-warrant-officer` (local Qwen4 fast lane — llama.cpp :8082). It has no cross-rank fallback. Explicit deep-rank callers cascade down through the local ranks when Strata is busy or unreachable — crossing models at the last hop (NemoChonk on :8080 to Qwen4 fast lane on :8082):

```
08-l-warrant-officer (local Qwen4 fast lane — default model; llama.cpp :8082)
11-l-lieutenant (explicit deep rank — local NemoChonk, Strata :8080)
  ↓ fail
10-l-second-lieutenant (local NemoChonk — Strata :8080)
  ↓ fail
08-l-warrant-officer (local Qwen4 fast lane — llama.cpp :8082)
  ↓ stop — every paid rank and explicit model id is explicit-only
[paid ranks + every explicit model id — explicit selection only]

04-l-sergeant (local NemoChonk low-effort executor — Strata :8080,
  ↓            Studio Nemotron fallback when its Strata deployment is absent)
08-l-warrant-officer (local Qwen4 fast lane — llama.cpp :8082)
```

Vision (-v ranks only, both engines verified image-capable — two edges forming
one bounded cycle):

```
08-l-warrant-officer-v (Qwen4 vision — default vision slot; llama.cpp :8082)
  ↓ fail        2026-12-28: fast-lane mtmd bug — a large image in a long
                prompt dies with "failed to decode mtmd chunk" (upstream
                llama.cpp issues 27408, 26108, 27862 — image chunks vs the
                draft KV cache under speculative decoding)
11-l-lieutenant-v (NemoChonk vision — Strata :8080)
  ↓ fail        back to the fast lane — the cycle is bounded (see below)

11-l-lieutenant-v (explicit deep vision rank — Strata :8080)
  ↓ fail        Strata busy or unreachable
08-l-warrant-officer-v (Qwen4 vision — llama.cpp :8082)
```

**The local ranks hold the same window.** Both local engines serve 262144 tokens, so `11-l-lieutenant`, `10-l-second-lieutenant`, `04-l-sergeant` (Strata) and `08-l-warrant-officer` (Qwen4 fast lane) all advertise 262144. Above 262144 tokens the local stack has no deployment left; only the paid ranks (1M) can hold such a prompt, and only by explicit selection.

Intra-rank deployment failover (order tiers within one name) is handled by LiteLLM under the same model name — e.g. `14-r-major` Kimi → Z.ai → DeepSeek or `04-l-sergeant` Strata → Studio Nemotron. `router_settings.fallbacks` only crosses ranks, and only within the free/local stack — the text chains descend the ladder, and the one vision reverse edge climbs back up (see the bounded-cycle note below):

```yaml
router_settings:
  fallbacks:
    - 11-l-lieutenant: [10-l-second-lieutenant]   # two hops via max_fallbacks: 2 (11 -> 10 -> 08)
    - 10-l-second-lieutenant: [08-l-warrant-officer]
    - 04-l-sergeant: [08-l-warrant-officer]        # its local engines may be absent (gaming gate)
    - 11-l-lieutenant-v: [08-l-warrant-officer-v]   # vision cascade stays inside -v ranks
    - 08-l-warrant-officer-v: [11-l-lieutenant-v]   # 2026-12-28: fast-lane vision bug at depth → deep lane
  max_fallbacks: 2
  # all paid ranks and all explicit model ids: explicit-only, no fallback in or out
```

**No fallback between paid ranks** — `12-r-captain`, `12-r-captain-v`, `13-r-captain-commandant`, `14-r-major`, `14-r-major-v`, `15-r-lieutenant-colonel`, `15-r-lieutenant-colonel-v`, `16-r-brigadier-general`, `16-r-brigadier-general-v` are explicit selections. Auto-fallback across them would silently escalate cost, and circular fallbacks are unreliable in LiteLLM (it does not retry 4xx errors, and warns against cycles).

**The vision pair is the one deliberate cycle** — `11-l-lieutenant-v → 08-l-warrant-officer-v` and, since 2026-12-28, the reverse. It stays inside the free local stack, and it is bounded by construction: LiteLLM's fallback runner (litellm 1.86.0, `run_async_fallback` in `router_utils/fallback_event_handlers.py`) skips a fallback naming the group it is already on and raises once the hop depth reaches `max_fallbacks`. On the primary (`max_fallbacks: 2`) the worst case is `08-l-warrant-officer-v → 11-l-lieutenant-v → 08-l-warrant-officer-v` — three attempts, then the original error; the delegating laptop-p16 instance rewrites the budget to 7 (the delegation hop plus every order tier on the way must fit), which bounds the same cycle at more attempts, still finitely. The paid-rank cycle caution above stays binding there; the free vision pair costs quota nothing. The reverse edge exists because the Qwen4 fast lane cannot serve a large image inside a long prompt: on 2026-12-28 a 1024×1024 image at ~48k prompt tokens returned 500 deterministically, while the same image at ~9k tokens and a 32px image at ~48k tokens both answered — the llama.cpp server failed the image chunk with the "no KV slot" return (`failed to decode mtmd chunk, res = 1`) far below the served 262144 window, on the qwen4-rtx3060 fork with MTP speculative decoding (the upstream issue family above). Deep vision work therefore lands on NemoChonk instead of a 500-retry loop.

**Vision routing is client-side, and the proxy does no vision filtering.** opencode (and pi) only send images to names marked attachment-capable — the `-v` ranks and the attachment-flagged explicit ids (`kimi-for-coding`, `k3`, `k3-256k`, `k3.1-pro`, `glm-5.3-flash`, `deepseek-flash`). The plain `14-r-major` rank is **not** in that list (text-only by contract), so an image never lands on a plain rank. (LiteLLM 1.86.0 does **not** filter vision-incapable deployments out pre-call — no such check exists — so every deployment behind a `-v` name is image-capable per the verification above, and the client gates the modality.)

Paid escalation is handled outside LiteLLM's automatic fallback chain — it is triggered when the user explicitly selects a paid rank or id, or when a higher-level orchestrator decides to escalate.

## High-speed models: existence and why we don't use them

High-speed variants exist across the ranked subscriptions but **we don't deploy them**. They are mapped to the rank of their standard twin (see the complete mapping) so the ladder stays complete:

| Provider | Standard model (deployed) | High-speed variant (documented, not deployed) | Cost difference |
|---|---|---|---|
| **Z.ai** | `glm-5.3`, `glm-5.3-flash` | `glm-5.3-highspeed`, `glm-5.2-highspeed` (plan), `glm-5.3-flashx` / `glm-5.3-flashx-legal` (Standard API only) | Same model on faster GPU; flashx not on the plan. |
| **Kimi** | `k3.1-pro`, `kimi-for-coding` | `k3.1-pro-highspeed`, `kimi-for-coding-highspeed` | ~2× quota (K3.1), ~3× quota / ~6× speed (K2.7 HS). Same weights, same quality. |
| **DeepSeek** | `deepseek-flash` | none — V4.1 Flash is the fast default | N/A. |

Decision (unchanged): the standard id on every subscription — same output, lower quota cost, and agent work doesn't care about streaming latency.
