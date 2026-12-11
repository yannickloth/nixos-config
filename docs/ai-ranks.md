# AI Ranks — Belgian Air Component

All rank names in English, using the Belgian Air Component (Luchtcomponent / Force aérienne) structure. The complete hierarchy provides room for many models to be slotted in without saturation.

**A rank name is a pure abstraction over the models currently holding the slot.** It never contains a model name, provider name, or implementation detail (dense/sparse, quant, backend). The only permitted suffix is a *feature* suffix — currently `-v` for the vision-capable slot of a rank. **Multiple models may share one rank** (docs/ai-ranks.md is the source of truth; the proxy lists them as multiple deployments under a single model name).

**The ladder now covers every model of every ranked provider** — Z.ai Coding Plan, Kimi Code (legacy **Allegretto** plan), DeepSeek API, Hetzner Inference — plus the two local models (Swift 1.5 on Strata, Nemotron on Studio). The CheaperInference reseller catalogue (OpenAI/Anthropic) stays *outside* the ladder: the explicit pay-as-you-go pool, escalated by explicit selection, promoted to a general-officer rank only when a model moves into standing use.

Research date: 2026-11-21. Sources: Kimi Code docs (`kimi.com/code/docs/en/kimi-code/models`, `.../membership`) plus the live `GET /coding/v1/models` metadata, Z.ai docs (GLM-5.3, GLM-5.3-Flash/FlashX, and the devpack model-switching pages), DeepSeek API docs (`api-docs.deepseek.com` models & pricing, `GET /v1/models`), Hetzner docs (Inference API) plus the live route probe, hermes-agent #18990 / PR #18999 (third-party pixel tests against the Kimi coding endpoint, 2026-09/11), plus the repo's own pixel-color verification notes.

## Ranking rules

1. **Capability decides the slot.** Size bands are approximate and written for dense models; MoE models are slotted by capability (active params + knowledge capacity), not total params.
2. **Intra-rank deployment order** (proxy `litellm_params.order`, lowest first) is the standing rule: **subscription quota → pay-per-token API → free cloud → local**. A quota-exhausted subscription falls to the next tier, never the other way round.
3. **Every model of a ranked provider holds a slot**, including variants we deliberately do not deploy (high-speed twins, legacy auto-routed aliases): they are mapped to the slot of their standard twin so the ladder stays complete, and are excluded from deployments by the high-speed policy (below).
4. **Each ranked model also has one explicit proxy name**, spelled exactly like the upstream id (`k3.1-pro`, `glm-5.3-flash`, `deepseek-flash`, the four Hetzner ids, ...) for callers that want the model itself rather than a rank. A name never hides a cost class: the plan `glm-5.3` draws subscription quota, the cash twin `glm-5.3-payg` draws per-token billing.
5. **Paid ranks are explicit selections** — no cross-rank fallback in or out (silent cost escalation is worse than a visible error). The auto cascade stays inside the free stack.
6. **Vision lives on `-v` slots.** Plain ranks are text-only by contract even when their model is multimodal; every deployment behind a `-v` name is itself image-capable (verified where marked, provider-spec where marked TODO).

## Enlisted (OR-1 to OR-4)

| NATO | English | Model | Source | Purpose |
|---|---|---|---|---|
| OR-1 | **Private** | | | Sub-1B models. Space for tiny executors later. |
| OR-2 | **Corporal** | | | 1–3B models. Space for smaller executors. |
| OR-3 | **Corporal Chief** | | | 3–5B models. |
| OR-4 | **Sergeant** | `swift-1.5-iq3_s` (server-nike) / `swift-1.5-iq3_xxs` (laptop-p16) · `unsloth/NVIDIA-Nemotron-3.5-Bolt-E4B-GGUF` (fallback) | Strata (local, both hosts) + Unsloth Studio | Fast executor. Faithful instruction following, subagent-level tasks. The primary tier is the same Strata pair the Warrant Officer uses as its local fallback; the Studio Nemotron answers only when Strata is absent. |

## Warrant Officers (OR-5 to OR-9)

| NATO | English | Model | Source | Purpose |
|---|---|---|---|---|
| OR-5 | **First Sergeant** | | | 5–10B models. |
| OR-6 | **First Sergeant Chief** | | | 10–15B models. |
| OR-7 | **First Sergeant Major** | | | 15–20B models. |
| OR-8 | **Warrant Officer** | `Qwen/Qwen3.6-35B-A3B-FP8` (cloud) · `swift-1.5-iq3_s` (nike) / `swift-1.5-iq3_xxs` (p16) (local) | Hetzner (free cloud) + Strata (local) | Workhorse. One rank, two deployments — free-cloud primary, local Strata fallback. The two orders serve different models. Both are natively multimodal; the vision slot is the sibling rank `warrant-officer-v` (same two deployments). |
| OR-9 | **Chief Warrant Officer** | | | Reserved. |

## Junior Officers (OF-1a to OF-2)

| NATO | English | Model | Source | Purpose |
|---|---|---|---|---|
| OF-1a | **Second Lieutenant** | `Qwen3.8-27B` (primary) · `swift-1.5-iq3_s` (nike) / `swift-1.5-iq3_xxs` (p16) (fallback) | Hetzner Inference (free cloud) + Strata (local) | `Qwen3.8-27B` is the dense 27B at ~28 tok/s; cleaner output than the abliterated siblings. Falls back to the resident Strata model when the free cloud is absent. **The fallback is not a 27B:** Swift 1.5 ships twice — `Swift-1.5-Qwen3.8-27B` and `Swift1.5-Qwen3.8-Flash-Next` — and only the second is deployed (177B params; IQ3_S on server-nike, IQ3_XXS on laptop-p16). This rank therefore runs a larger model on its fallback than on its primary, which is why the fallback row is not the place to buy depth: it runs at `reasoning_effort: low`. |
| OF-1b | **Lieutenant** | `swift-1.5-iq3_s` (server-nike) / `swift-1.5-iq3_xxs` (laptop-p16) | Strata (local) | **Default model.** Deep reasoning, 256K context (the window Strata serves — `--max-context 262144`, live `n_ctx 262144` on both hosts; the 384K the model supports natively is not served here). Smart, reliable, delegates to lower ranks. Natively multimodal model; the vision slot is the sibling rank `lieutenant-v` (same model). |
| OF-2 | **Captain** | `deepseek-flash` (DeepSeek-V4.1-Flash-1017) | DeepSeek API (pay-per-token) | Cheapest paid coder above the free stack: 1M ctx, 384K out, image input, fastest in the pool. Vision slot: `captain-v`. $0.15/$0.60 off-peak. |

## Senior Officers (OF-3 to OF-5)

| NATO | English | Model | Source | Purpose |
|---|---|---|---|---|
| OF-3 | **Captain Commandant** | `glm-5-turbo` → `deepseek-v4-pro` | Z.ai Coding Plan → DeepSeek API | The mid paid coders, subscription first. `glm-5-turbo`: plan quota, 200K ctx, the GLM-5-generation turbo. `deepseek-v4-pro` (V4-Pro-0813): 1.6T params, hardest reasoning, best agentic knowledge, $0.66/$1.98 off-peak. Both text-only — no `-v` slot. |
| OF-4 | **Major** | `kimi-for-coding` (K2.8) → `glm-5.3-flash` → `deepseek-v4-pro` | Kimi → Z.ai → DeepSeek | Strong, not frontier. Order 1 `kimi-for-coding`: K2.8 Preview, performance close to K3, 1M. Order 2 `glm-5.3-flash`: native multimodal MoE (18B active), 1M, **3× the quota of glm-5.3** — a clear tier below it, hence Major and not Lieutenant Colonel. Order 3 `deepseek-v4-pro` (pay-per-token twin). Vision slot: `major-v` = `kimi-for-coding` (order 1 — image-capable per the docs and the live endpoint metadata, see Vision verification) → `glm-5.3-flash` (order 2, the 3×-quota fallback). |
| OF-5 | **Lieutenant Colonel** | `glm-5.3` → `k3` → `k3-256k` | Z.ai → Kimi | The frontier tier, all subscription. `glm-5.3`: dense flagship, 1M, text-only, SWE-bench Verified 95.4. `k3`: 2.8T / 104B active, 1M on Allegretto, natively multimodal, ties GLM-5.3 on the Intelligence Index (SWE-bench 93.4). `k3-256k`: same model, 262K window, ~half the quota. |
| OF-5 | **Lieutenant Colonel** (vision) | `k3` → `k3-256k` | Kimi | The rank's image-capable deployments (model table: image+video for k3, image only for k3-256k; live `GET /coding/v1/models` confirms `supports_image_in: true`, third-party pixel tests answered correctly — see Vision verification). `glm-5.3` is absent — text-only model. |

## General Officers (OF-6 to OF-9)

| NATO | English | Model | Source | Purpose |
|---|---|---|---|---|
| OF-6 | **Brigadier General** | `k3.1-pro` | Kimi (Allegretto) | The strongest model in the stack: 3T-class flagship, 1M context (Allegretto's 1M tier), **thinking-only** — requests with thinking disabled are rejected; the proxy carries `reasoning_effort: high`, though that pin is currently dropped before it leaves the proxy — see "Reasoning effort and thinking budget". Vision slot: `brigadier-general-v` (model table: image+video; live pixel test 2026-11-17 answered correctly — see Vision verification). |
| OF-6 | **Brigadier General** (vision) | `k3.1-pro` | Kimi | The `-v` sibling of Brigadier General. |
| OF-7 | **Major General** | | | Reserved: paid model promoted to standing use. |
| OF-8 | **Lieutenant General** | | | Reserved: paid model promoted to standing use. |
| OF-9 | **General** | | | Reserved: paid model promoted to standing use. |

## Complete model → rank mapping

Every model id served by the four ranked providers, mapped to its rank. "Deployed" = wired in `services/litellm-proxy.nix`; "documented" = mapped to a rank but not deployed (high-speed policy or legacy alias).

### Z.ai Coding Plan (`https://api.z.ai/api/coding/paas/v4`, subscription)

| Model ID | Rank | Deployed | Notes |
|---|---|---|---|
| `glm-5.3` | Lieutenant Colonel (OF-5) | yes | Dense 92-layer flagship, 1M ctx, 128K (131,072) out, text-only. **Reasoning always on** — `thinking: disabled` requests are rejected; `reasoning_effort` low/high/max, default max (Z.ai recommends `max` for agent work). Credit mult 6.9/1.7/24. Off-peak (weekends + Mon–Fri 06:00–10:00 UTC) at 50% credits. |
| `glm-5.3-highspeed` | Lieutenant Colonel (OF-5) | no | Same model on faster GPU. Not deployed per the high-speed policy (same output, same quota class). |
| `glm-5.3-flash` | **Major (OF-4)** — a tier below `glm-5.3` | yes | Sparse MoE (320B total / 18B active), **native multimodal** — the first GLM with video/image/text/file input, 1M ctx, 128K out, 3× the quota of `glm-5.3`, cheaper credits (2.3/0.56/8). Reasoning always on; Z.ai recommends `reasoning_effort: max`. |
| `glm-5-turbo` | Captain Commandant (OF-3) | yes | GLM-5-generation turbo, 200K ctx, 131K out, text-only. |
| `glm-5.2` | Lieutenant Colonel (OF-5) | no (alias) | Auto-routed to `glm-5.3` on the plan; consumes GLM-5.3 credits. Serves the same deployment, so it holds the same rank without its own proxy entry. |
| `glm-5.2-highspeed` | Lieutenant Colonel (OF-5) | no (alias) | High-speed twin of the `glm-5.2` alias. |
| `glm-5.1` | Lieutenant Colonel (OF-5) | no (alias) | Auto-routed to `glm-5.3`; same credits. |
| `glm-4.7` | Major (OF-4) | no (alias) | Auto-routed to `glm-5.3-flash` on the plan; consumes flash credits. |
| `glm-5.3-flashx` | Major (OF-4) | no | Pay-per-token Standard API only (officially not on the Coding Plan). Same model, faster serving. |
| `glm-5.3-flashx-legal` | Major (OF-4) | no | Specialized (legal) twin of `glm-5.3-flash`; Standard API only. Not needed for agent work. |

### Kimi Code — legacy Allegretto plan (`https://api.kimi.com/coding/v1`, subscription)

Allegretto is a **legacy** plan (the new ladders are Plus/Pro/Max/Ultra). On Allegretto: Kimi Code is entitled, `k3.1-pro` and `k3` get **1M context** (the 1M tier unlocks at Allegretto), and every HighSpeed id is available.

| Model ID | Rank | Deployed | Notes |
|---|---|---|---|
| `k3.1-pro` | Brigadier General (OF-6) | yes | 3T-class flagship, thinking-only (`reasoning_effort` low/high/max, default high, cannot be disabled), 1M. Image+video input (model table; live pixel test 2026-11-17 answered correctly). |
| `k3.1-pro-highspeed` | Brigadier General (OF-6) | no | Same model, ~2–3× speed, ~2× quota. Not deployed per the high-speed policy. |
| `k3` | Lieutenant Colonel (OF-5) | yes | 2.8T params / 104B active, natively multimodal (MoonViT-V2), 1M on Allegretto. Image+video input (model table; live pixel tests 2026-09 answered correctly). |
| `k3-256k` | Lieutenant Colonel (OF-5) | yes | Same model, 262K window, ~½ the quota of `k3`. Image-only input (model table; live `GET /coding/v1/models`: `supports_image_in: true`). |
| `kimi-for-coding` | Major (OF-4) | yes | K2.8 Preview — performance close to K3, 1M. `reasoning_effort` default `max`. Image+video input (model table; live `GET /coding/v1/models`: `supports_image_in: true`; third-party pixel tests answered correctly — the earlier "endpoint does not decode" finding is superseded, see Vision verification). |
| `kimi-for-coding-highspeed` | Major (OF-4) | no | K2.7 Code HighSpeed: same coding ability, ~5–6× speed, ~3× quota, 262K. Not deployed per the high-speed policy. |

### DeepSeek API (`https://api.deepseek.com`, pay-per-token)

Official pricing page (2026-11-21): both models 1M ctx / 384K (393,216) out; peak hours Mon–Fri 01:00–04:00 + 06:00–10:00 UTC **excluding Chinese public holidays**; concurrency 2,500/500.

| Model ID | Rank | Deployed | Notes |
|---|---|---|---|
| `deepseek-flash` (serves DeepSeek-V4.1-Flash-1017) | Captain (OF-2) | yes | 1M ctx, 384K (393,216) out, image input, thinking + non-thinking (default thinking), $0.15/$0.60 off-peak. Legacy ids `deepseek-v4-flash` / `deepseek-v4-flash-vision-exp` route here and bill Flash prices. Vision slot: `captain-v`. |
| `deepseek-v4-pro` (serves DeepSeek-V4-Pro-0813) | Captain Commandant (OF-3), also a Major order-3 deployment | yes | 1.6T params, 1M ctx, 384K (393,216) out, text-only, hardest reasoning / best agentic knowledge, $0.66/$1.98 off-peak. |

### Hetzner Inference (`https://inference.hetzner.com/v1`, free while the experiment runs)

The official docs list the base URL as `https://inference.hetzner.com/api/v1`; the 2026-11-21 live probe found **both** `/v1` (used by the deployments) and `/api/v1` answering (401 without a key). Rate limits per key: 4M input / 100K output tokens, 10 requests per 60s window.

Four ids over two serving deployments, all `max_model_len` 262144, all accepting images:

| Model ID | Rank | Deployed | Notes |
|---|---|---|---|
| `Qwen/Qwen3.6-35B-A3B` | Warrant Officer (OR-8) | yes (explicit id) | 35B total / 3B active MoE, served from the FP8 weights — alias of the FP8 id. |
| `Qwen/Qwen3.6-35B-A3B-FP8` | Warrant Officer (OR-8) | yes (explicit id + rank primary) | `warrant-officer`'s primary deployment. Natively multimodal (verified). |
| `Qwen/Qwen3.8-27B` | Second Lieutenant (OF-1a) | yes (explicit id) | Dense 27B — alias of the bare id. |
| `Qwen3.8-27B` | Second Lieutenant (OF-1a) | yes (explicit id + rank) | 28 tok/s. Also accepts images (verified). |

### Local models (Unsloth Studio, Strata)

| Model | Rank | Purpose |
|---|---|---|
| `swift-1.5-iq3_s` (Swift 1.5 Flash-Next, IQ3_S, via Strata on **server-nike**) | Sergeant (OR-4) order 1, Lieutenant (OF-1b) order 1, Lieutenant-v order 1, Warrant Officer (OR-8) order 2, Warrant Officer-v order 2, Second Lieutenant (OF-1a) order 2 | One of two Strata instances. In the NixOS proxy (server-nike) **every** local rank carries a deployment on **both** hosts, weighted 65/35 (this host 65; the router picks by in-flight count since 2026-12-11, so the weights are provenance only), because either host may answer any local rank — the pair is one logical local engine, not a per-host role split. The p16/CachyOS proxy instead carries one `127.0.0.1:8080` row per rank, so its half answers locally and delegates the rest. One model per instance serves every local tier because a host cannot hold two at once, and a swap costs a load plus decode rate. |
| `swift-1.5-iq3_xxs` (the same model family, IQ3_XXS, via Strata on **laptop-p16**) | the same six rows at the same orders, weight 35 (provenance only: `least-busy` picks the free engine) | The same logical engine's second half; the `-v` slots use it too. It keeps the smaller quant because laptop-p16 is RAM-bound: an IQ3_S run misses the expert arena there. |
| `unsloth/NVIDIA-Nemotron-3.5-Bolt-E4B-GGUF` (Unsloth Studio) | Sergeant (OR-4) fallback | Answers only when the Strata engine is absent; it costs a model load. |

**Quant tier differs per host on purpose.** `server-nike` serves
`Swift-Qwen3.8-Flash-Next-GSQ-RCO-IQ3_S` (46.84 GiB expert arena; KLD 0.144674
against Swift BF16): its 48 GiB hugepage pool (`vm.nr_hugepages` 24576 covers
the 23983-page arena) and its two RTX 3060 cards hold it. `laptop-p16` serves
`...-IQ3_XXS` (39.97 GiB arena; KLD 0.240139): RAM is the scarce resource
there, and its 44 GiB pool is 1455 pages short of the IQ3_S arena, so an IQ3_S
run would read experts from the file (3.6 tok/s measured, against 67-70 tok/s
when covered). The two hosts therefore put two quantizations behind one proxy
rank. That is accepted because the GSQ-RCO card reports ~100% BF16 recovery at
both tiers and its task averages do not order monotonically with KLD, so the
quality difference does not resolve at task level — while the throughput cost
of IQ3_S on laptop-p16 would be large. The earlier policy was one tier on both
hosts; server-nike moved to IQ3_S on 2026-12-09.

## Reasoning effort and thinking budget (Strata)

Strata accepts `reasoning_effort` on `POST /v1/chat/completions` and maps the
client spelling onto the three levels the model template knows
(`serve/frontend.py:199-202`, template `chat_template.jinja:46-54`):

| Client sends | Reaches the model |
|---|---|
| `none`, `off`, `minimal`, `disabled`, `false` | `enable_thinking: false` |
| `low` | `low` |
| `medium` | `medium` |
| `high`, `xhigh`, `max`, `maximum` | **`xhigh`** |
| *(nothing)* | **`xhigh`** — the template's default |

So `high` is a spelling of `xhigh`, and an *unpinned* deployment already runs at
`xhigh`. The Swift card's `xhigh` row is therefore the baseline, not an
unreachable setting. The proxy pins the level **per rank**, because the rank is
the unit that declares what kind of work it does; the host and the agent are not.

| Rank | Level | Why |
|---|---|---|
| Sergeant (OR-4) | `low` **on the Strata rows only** | Fast executor: subagents, file edits, one-shot gates. Speed is the rank's contract. The order-2 Studio row carries no effort key: different model, different control surface. |
| Warrant Officer (OR-8) and `-v` | `low` **on the Strata rows only** | Those rows fire when the free cloud tier is exhausted or absent. At that point a shorter think beats 4.9 GPQA points. Order 1 (Hetzner) keeps the provider default. |
| Second Lieutenant (OF-1a) | `low` **on the Strata rows only** | Fallback for a cloud primary. Same reasoning as the Warrant Officer. |
| Lieutenant (OF-1b) and `-v` | **default `high` — no override** | The default model and the deep-reasoning rank. It carries most traffic, and the 4.9 points land here. |

The dial, measured on the Swift 1.5 card (GPQA-D / mean thinking tokens):
`xhigh` 89.60 / 7,823 · `low` 84.75 / 2,645 — a measured **2.96×** reduction in
thinking tokens for 4.85 GPQA points, against the level an unpinned deployment
already runs.

`low` is chosen over `medium` for quality, not for speed: `low` scores 1.01
GPQA **higher** (84.75 against 83.74) at **162 more** thinking tokens (2,645
against 2,483, +6.1%). It is not the cheaper of the two; a rank that cared only
about latency would take `medium`.

Measure the dial per host with one request: Strata streams
`delta.reasoning_content`, so the thinking-token count moves visibly. If it does
not move, the allowlist is missing (see the `drop_params` trap below) — that
applies to the level only, not the budget.

Sergeant also pins `temperature: 0.1` for deterministic execution. The Swift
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
| Sergeant (OR-4) | **4,096** | Swift's mean at `low` is 2,645, so this is 1.55× the mean: it catches runaways, not normal work |
| Warrant Officer (OR-8), `-v` | **8,192** | workhorse fallback, 3.1× the `low` mean |
| Second Lieutenant (OF-1a) | **8,192** | same trade as the Warrant Officer |
| Lieutenant (OF-1b), `-v` | **none** | the deep rank must not be truncated; a caller can still send its own |

1. It is **per request, not per task** — a 20-turn session can spend 20× the
   ceiling. It bounds per-turn latency, not task cost.
2. **`drop_params: true` silently eats the LEVEL.** LiteLLM gates
   `reasoning_effort` per model; for an id it does not know
   (`swift-1.5-iq3_xxs`) it removes the parameter with no error and no warning.
   Every local row therefore lists
   `allowed_openai_params: ["reasoning_effort", "reasoning_budget_tokens"]`.
   **Only the level needs the allowlist.** `reasoning_budget_tokens` is not an
   OpenAI parameter, so LiteLLM routes it into `extra_body` through
   `add_provider_specific_params_to_optional_params` (`utils.py:4816-4846`),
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
(`serve/server.py:5070`). The level is a default; the budget is a ceiling. Do
not assume a rank holds either against a caller that asks for another.

**Eight cloud rows pin `reasoning_effort` and those pins are inert today.**
`major`, `major-v`, `lieutenant-colonel`, `brigadier-general`,
`brigadier-general-v`, `k3.1-pro`, `glm-5.3`, `glm-5.3-flash` are all `openai/`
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

### Rank names (one name per rank; deployments ordered subscription → pay-per-token → free cloud → local)

| Rank | Proxy name | Deployments (model @ backend, order) | Context | Notes |
|---|---|---|---|---|
| Sergeant (OR-4) | `sergeant` | 1: `swift-1.5-iq3_s` @ Strata (server-nike; the p16 twin serves IQ3_XXS) · 2: Nemotron @ Studio | 262144 / 128256 | `temperature: 0.1`, `max_parallel_requests: 1`, explicit-only; order 2 is last resort. |
| Warrant Officer (OR-8) | `warrant-officer` | 1: `Qwen/Qwen3.6-35B-A3B-FP8` @ Hetzner · 2: `swift-1.5-iq3_s` @ Strata (server-nike; the p16 twin serves IQ3_XXS) | 262144 / 262144 | free-cloud primary, local Strata fallback; different models per order, same window. |
| Warrant Officer (vision) | `warrant-officer-v` | same deployments as `warrant-officer` | 262144 / 262144 | the `-v` slot carries vision (both deployments verified). |
| Second Lieutenant (OF-1a) | `second-lieutenant` | 1: `Qwen3.8-27B` @ Hetzner · 2: `swift-1.5-iq3_s` @ Strata (server-nike; the p16 twin serves IQ3_XXS) | 262144 / 262144 | free cloud primary; the resident local model is the fallback. |
| Lieutenant (OF-1b) | `lieutenant` | `swift-1.5-iq3_s` @ Strata (server-nike) + `swift-1.5-iq3_xxs` @ Strata (laptop-p16) | 262144 | **default**; `max_parallel_requests: 1`; 262144 is the window the engine serves (`--max-context`, live `n_ctx`), not the model's native 384K. |
| Lieutenant (vision) | `lieutenant-v` | same deployment as `lieutenant` | 262144 | the `-v` slot carries vision (verified). |
| Captain (OF-2) | `captain` | `deepseek-flash` @ DeepSeek | 1048576 | pay-per-token, explicit; cost-mapped. |
| Captain (vision) | `captain-v` | `deepseek-flash` @ DeepSeek | 1048576 | image input per `GET /v1/models`. |
| Captain Commandant (OF-3) | `captain-commandant` | 1: `glm-5-turbo` @ Z.ai · 2: `deepseek-v4-pro` @ DeepSeek | 200000 / 1048576 | subscription first; both text-only (no `-v`). |
| Major (OF-4) | `major` | 1: `kimi-for-coding` @ Kimi · 2: `glm-5.3-flash` @ Z.ai · 3: `deepseek-v4-pro` @ DeepSeek | 1048576 / 1000000 / 1048576 | text-only by contract (all three deployments are image-capable; images are addressed to major-v); quota-exhausted Kimi falls to Z.ai, then cash. |
| Major (vision) | `major-v` | 1: `kimi-for-coding` @ Kimi · 2: `glm-5.3-flash` @ Z.ai | 1048576 / 1000000 | K2.8 per docs + live endpoint metadata (see Vision verification); glm-5.3-flash is the 3×-quota fallback. |
| Lieutenant Colonel (OF-5) | `lieutenant-colonel` | 1: `glm-5.3` @ Z.ai · 2: `k3` @ Kimi · 3: `k3-256k` @ Kimi | 1000000 / 1048576 / 262144 | the pre-call context check drops the 262K row above 262K. |
| Lieutenant Colonel (vision) | `lieutenant-colonel-v` | 1: `k3` @ Kimi · 2: `k3-256k` @ Kimi | 1048576 / 262144 | `glm-5.3` absent (text-only model). |
| Brigadier General (OF-6) | `brigadier-general` | `k3.1-pro` @ Kimi | 1048576 | thinking-only; proxy pins `reasoning_effort: high`. |
| Brigadier General (vision) | `brigadier-general-v` | `k3.1-pro` @ Kimi | 1048576 | model table image+video; live pixel test 2026-11-17 answered correctly (see Vision verification). |

### Explicit model names (one name per ranked model, spelled like the upstream id)

| Proxy name | Backend | Rank it belongs to |
|---|---|---|
| `k3.1-pro` | Kimi | Brigadier General |
| `k3` | Kimi | Lieutenant Colonel |
| `k3-256k` | Kimi | Lieutenant Colonel |
| `kimi-for-coding` | Kimi | Major |
| `glm-5.3` | Z.ai Coding Plan | Lieutenant Colonel |
| `glm-5.3-flash` | Z.ai Coding Plan | Major |
| `glm-5-turbo` | Z.ai Coding Plan | Captain Commandant |
| `deepseek-flash` | DeepSeek API | Captain |
| `deepseek-v4-pro` | DeepSeek API | Captain Commandant (and Major order 3) |
| `Qwen/Qwen3.6-35B-A3B` · `Qwen/Qwen3.6-35B-A3B-FP8` | Hetzner | Warrant Officer |
| `Qwen/Qwen3.8-27B` · `Qwen3.8-27B` | Hetzner | Second Lieutenant |

Explicit names are single-deployment: one name = exactly one provider's deployment, no intra-name failover, no cross-rank fallback in or out. Asking for the id means asking for that model on that provider.

**Unranked pay-as-you-go (CheaperInference only; explicit selection).** `deepseek-v4.1-flash`, `gpt-5.6-luna`, `claude-sonnet-5.5`, `claude-opus-5.5`, and `glm-5.3-payg` (the cash twin of the Coding Plan's `glm-5.3` — named `-payg` so a call site can never mistake per-token billing for subscription quota). `gpt-5.6-sol` and `claude-fable-5` exist in the reseller catalogue as frontier options but have no deployment; add one when a task needs it.

## Vision verification

Every deployment behind a `-v` name (or carrying `attachment = true`) must actually see images:

- **Verified by repo pixel-color tests (1×1 red/blue):** `warrant-officer` / `warrant-officer-v` (Hetzner FP8 verified; local fallback is Swift 1.5 on Strata — the same weights that answered the `lieutenant-v` tests, and the live `GET :8080/v1/models` reports `input_modalities: [text, image]`), `second-lieutenant` (Qwen3.8-27B), `lieutenant` / `lieutenant-v` (Swift 1.5 on Strata).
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

    Expected: `red`. Repeat with `"major-v"` and `"k3.1-pro"` (via their `-v`/explicit names) to cover the remaining Kimi rows.
- **Provider spec (DeepSeek/Z.ai):** `deepseek-flash` lists `input_modalities: [text, image]` in `GET /v1/models`; GLM-5.3-Flash is Z.ai's documented multimodal line (video/image/text/file input).

No fallback is ever added to a `-v` rank on the strength of an unverified flag: a vision request to an unverified `-v` name is fine (it stays on that one deployment), but auto-cascades only cross verified ranks.

## Pay-as-you-go (unranked)

The CheaperInference pool is the only unranked pool. Accessed by **explicit selection, never auto-fallback**; tiers are **cost-ordered (cheapest first)**, not capability-ordered. It spans from below to above the frontier rank and occupies general-officer slots only when a model is promoted to standing use.

| Tier | Models | Provider | Notes |
|---|---|---|---|
| 1 | `deepseek-v4.1-flash` | CheaperInference | Same model as Captain's `deepseek-flash`, 56% off list ($0.07/$0.26). |
| 2 | `gpt-5.6-luna` | CheaperInference | 1.1M ctx, OpenAI. $0.08/$0.48 via CI. |
| 2 | `claude-sonnet-5.5` | CheaperInference | Anthropic. $1.67/$8.35 via CI (17% off list). |
| 3 | `claude-opus-5.5` | CheaperInference | Anthropic. $2.60/$13.00 via CI (35% off list). |
| 3 | `glm-5.3-payg` | CheaperInference | Per-token twin of the Coding Plan's `glm-5.3`. |
| 4 | `gpt-5.6-sol` · `claude-fable-5` | CheaperInference | OpenAI / Anthropic flagships; no deployment yet. |

## Fallback Strategy

The lieutenant is the default. When it fails (Strata busy, overloaded, or not reachable), the request cascades down through the free-cloud/local stack:

```
lieutenant (local, deep reasoning — Strata on laptop-p16)
  ↓ fail
second-lieutenant (Hetzner free cloud → resident Strata model on server-nike)
  ↓ fail
warrant-officer (Hetzner free cloud → resident Strata model on server-nike)
  ↓ stop — sergeant is explicit-only
[paid ranks + every explicit model id — explicit selection only]
```

**Local and free-cloud ranks hold the same window.** Strata now serves 262144 tokens, so `lieutenant`, `second-lieutenant` and the Strata tiers of `sergeant` / `warrant-officer` all advertise 262144. The pre-call context check therefore no longer moves a long prompt from the local rank to the free cloud. Above 262144 tokens the free stack has no deployment left; only the paid ranks (1M) can hold such a prompt, and only by explicit selection.

Intra-rank deployment failover (order tiers within one name) is handled by LiteLLM under the same model name — e.g. `major` Kimi → Z.ai → DeepSeek, `warrant-officer` cloud → local Strata, or `sergeant` Strata → Studio Nemotron. `router_settings.fallbacks` only crosses ranks, and only downward through the free stack:

```yaml
router_settings:
  fallbacks:
    - lieutenant: [second-lieutenant, warrant-officer]
    - second-lieutenant: [warrant-officer]
    - lieutenant-v: [warrant-officer-v]   # vision cascade stays inside -v ranks
  max_fallbacks: 2
  # sergeant, all paid ranks, all explicit model ids: explicit-only, no fallback in or out
  # (sergeant's own order-2 Studio tier is intra-rank, not a cross-rank fallback)
```

**No fallback between paid ranks** — `captain`, `captain-v`, `captain-commandant`, `major`, `major-v`, `lieutenant-colonel`, `lieutenant-colonel-v`, `brigadier-general`, `brigadier-general-v` are explicit selections. Auto-fallback across them would silently escalate cost, and circular fallbacks are unreliable in LiteLLM (it does not retry 4xx errors, and warns against cycles).

**Vision routing is client-side, and the proxy does no vision filtering.** opencode (and pi) only send images to names marked attachment-capable — the `-v` ranks and the attachment-flagged explicit ids (`kimi-for-coding`, `k3`, `k3-256k`, `k3.1-pro`, `glm-5.3-flash`, `deepseek-flash`). The plain `major` rank is **not** in that list (text-only by contract), so an image never lands on a plain rank. (LiteLLM 1.86.0 does **not** filter vision-incapable deployments out pre-call — no such check exists — so every deployment behind a `-v` name is image-capable per the verification above, and the client gates the modality.)

Paid escalation is handled outside LiteLLM's automatic fallback chain — it is triggered when the user explicitly selects a paid rank or id, or when a higher-level orchestrator decides to escalate.

## High-speed models: existence and why we don't use them

High-speed variants exist across the ranked subscriptions but **we don't deploy them**. They are mapped to the rank of their standard twin (see the complete mapping) so the ladder stays complete:

| Provider | Standard model (deployed) | High-speed variant (documented, not deployed) | Cost difference |
|---|---|---|---|
| **Z.ai** | `glm-5.3`, `glm-5.3-flash` | `glm-5.3-highspeed`, `glm-5.2-highspeed` (plan), `glm-5.3-flashx` / `glm-5.3-flashx-legal` (Standard API only) | Same model on faster GPU; flashx not on the plan. |
| **Kimi** | `k3.1-pro`, `kimi-for-coding` | `k3.1-pro-highspeed`, `kimi-for-coding-highspeed` | ~2× quota (K3.1), ~3× quota / ~6× speed (K2.7 HS). Same weights, same quality. |
| **DeepSeek** | `deepseek-flash` | none — V4.1 Flash is the fast default | N/A. |
| **Hetzner** | all four ids | none | Already the fast option. |

Decision (unchanged): the standard id on every subscription — same output, lower quota cost, and agent work doesn't care about streaming latency.
