# LiteLLM Proxy Design

> **Host status (2026-12-22): laptop-p16 is in repair and offline.** Its peer
> rows in `services/litellm-proxy.nix` are commented out, so server-nike serves
> only its own loopback Strata rows; the direct `strata-p16` provider in
> `users/opencode.nix` is gated to laptop-p16 itself (absent on every other
> host), and the `http://laptop-p16:5000/` Nix cache substituter is commented
> out in `roles/nix.nix`. Laptop-p16's own config is left as is; restore those
> uses when the host returns. The design below describes the normal two-host
> arrangement.

## Purpose

One OpenAI-compatible endpoint for every agent on every host:

```
http://server-nike:4000/v1
```

opencode, pi and any other client speak the same protocol and select a **rank
name** (the ladder in `docs/ai-ranks.md`), an **explicit model id** of a ranked
model (spelled like the upstream id), or an **unranked pay-as-you-go id**
(CheaperInference only). The proxy owns routing, deployment priority, retries,
timeouts, cross-rank fallbacks and cost tracking.

The proxy runs on **server-nike** and on **laptop-p16**, with the same config
on both. Each instance's loopback rows point at the Strata / Unsloth Studio
engines that run on its own host. Both proxy hosts' clients (opencode, pi,
hermes) use the local instance on loopback (`http://127.0.0.1:4000/v1`).
**server-nike is the primary**: the laptop-p16 instance forwards every request
to it first (see "Delegation and central logging"). server-nike then prices and
counts the global AI use in one place. When server-nike is unreachable,
laptop-p16 answers from its own deployments. The loopback endpoint keeps
working. The other hosts (laptop-hera, laptop-xps, desktop-leto) are clients of
the server-nike instance over Tailscale. Every proxy host exposes `tcp/4000` to
the LAN and tailnet via `lib.privateNetRules`.

The gateway is the primary path, not the only one. `users/opencode.nix` also
defines one direct provider per backend (Z.ai Coding Plan, Kimi, DeepSeek,
CheaperInference, the Strata NemoChonk engine, Unsloth Studio), so every configured
harness (opencode/opencode-desktop, pi, hermes, Freehand, Dial, Magpie,
DeepSeek Harness) keeps working when server-nike, the `litellm-proxy` unit or
the Tailscale path to it is down. Direct selection is explicit — clients do not
fail over across providers automatically (see "Client wiring").

## Topology

```
opencode / pi / hermes ── server-nike (NixOS): http://127.0.0.1:4000/v1
                        ├─ laptop-p16 (NixOS): http://127.0.0.1:4000/v1
                        └─ every other host:   http://server-nike:4000/v1
    │
    ▼
LiteLLM proxy (server-nike and laptop-p16, loopback for local backends)
    ├──→ server-nike proxy server-nike:4000          (laptop-p16 order-0 delegation)
    ├──→ PostgreSQL 18    127.0.0.1:5432              (admin UI, keys, spend)
    ├──→ Strata           127.0.0.1:8080/v1          (04-l-sergeant, 10-l-second-lieutenant, 11-l-lieutenant / -v)
    ├──→ Qwen4 fast lane  127.0.0.1:8082/v1          (08-l-warrant-officer / -v, llama.cpp MTP + MoE cache)
    ├──→ Unsloth Studio   127.0.0.1:8888/v1          (04-l-sergeant order-2 tier only)
    ├──→ Strata           laptop-p16:8080/v1         (11-l-lieutenant; DISABLED while laptop-p16 is in repair — rows commented out)
    ├──→ DeepSeek         api.deepseek.com           (paid, explicit)
    ├──→ Z.AI             api.z.ai/api/coding/paas/v4 (paid subscription, explicit)
    ├──→ Kimi             api.kimi.com/coding/v1     (paid subscription, explicit)
    └──→ CheaperInference api.cheaperinference.com/v1 (paid, explicit)
```

## Delegation and central logging

server-nike is the primary instance. It is also the collector of record. The
laptop-p16 instance forwards every model to server-nike. To do this it uses
`delegateProxyBaseURL`: one extra `order: 0` deployment per model name. The
primary then routes the request. The primary also writes the request to its
PostgreSQL spend log. A delegated request is priced and counted once, on
server-nike. The delegated row on laptop-p16 carries zero cost. The same
usage is never counted twice. Delegation also raises `router_settings`'s
`max_fallbacks` from 2 to 7. LiteLLM spends the fallback budget on the order
tiers before the cross-rank cascade. The longest cascade is 11-l-lieutenant to
10-l-second-lieutenant to 08-l-warrant-officer. Starting from 11-l-lieutenant's delegated row,
one hop reaches 11-l-lieutenant's local tier, three walk 10-l-second-lieutenant's tiers,
and three more cover 08-l-warrant-officer: 7. A LiteLLM build that carries the
requested tier into the cascade skips the target's delegated row and needs
fewer hops. 7 is the maximum over the documented chains, so it covers both
behaviours.

When server-nike is unreachable, the `order: 0` deployment fails. The router
then drops to the local deployments that follow it. Those rows are unchanged.
They keep their own order tiers and their own failover. laptop-p16 continues to
answer ranks, explicit ids and the unranked pool from its local Strata and
Unsloth engines. It also answers from the cloud providers directly. That
traffic is the only part the central spend log cannot see. It is also exactly
the traffic that a primary outage produces.

This default-first rule is structural, not a property of the routing strategy.
LiteLLM filters deployments to the lowest `order` tier **before** it applies
`routing_strategy` (upstream LiteLLM 1.86.0 `router.py`, line 10195), so `least-busy` can never pick a local
laptop-p16 row while the delegated row is healthy. Verified 2026-12-11 against
the generated laptop-p16 config (33 model groups, 77 rows): every group carries
exactly one `order: 0` row at `http://server-nike:4000/v1` with
`num_retries: 0`, and no local row sits at order 0. `tests/unit.nix`
(`testDelegationIsDefaultFirst`) asserts the same shape, so a later edit cannot
quietly promote a local row above the delegation.

Two operational notes:

- The delegation authenticates with `LITELLM_MASTER_KEY`, which
  `derive-keys-env.py` (NixOS) and the home-manager derive script (CachyOS)
  export from the shared secret on every proxy host. A rotation is picked up
  without a rebuild. The primary therefore records the traffic under the shared
  master key, not under a per-client key. Set the OpenAI `user` field in the
  request body to keep per-client attribution.
- The delegated row uses larger budgets than the primary's own rows
  (`timeout: 900` against 600, `stream_timeout: 300` against 180). A legitimate
  Strata lazy load on the primary is then never cut off here. One attempt only
  (`num_retries: 0`) keeps an outage short. A failed primary normally fails
  quickly: `NXDOMAIN` for the MagicDNS name, or `ECONNREFUSED`. Only a
  black-holed route can hold the request until the stream budget expires. This
  wait is the cost of a correct failover during a slow primary. Resolution
  stays on MagicDNS and adds no static host entry. A down tailnet then fails
  the name early. It does not hold a stale address.
- Both proxy units set `DISABLE_AIOHTTP_TRANSPORT=True`. LiteLLM 1.86.0
  defaults to `AiohttpTransport` (`litellm/__init__.py`,
  `llms/custom_httpx/http_handler.py`), which resolves names with
  `aiodns`/c-ares instead of system `getaddrinfo`. c-ares bypasses NSS and
  fails on MagicDNS short names; on Tailscale FQDNs it also aborts when the
  empty `AAAA` answer (`NODATA`) accompanies a valid `A` record. The router
  then drops every delegated row to the local fallback. `httpx` uses system
  `getaddrinfo` and resolves MagicDNS names on both CachyOS and NixOS.

## Load distribution across the local engines (2026-12-27 topology)

server-nike now runs **two different local models**, one per GPU:
NemoChonk-Nano-95B-A7B on Strata ``:8080`` (GPU0; 04/10/11 and `11-l-lieutenant-v`)
and Qwen4-35B-A3B on the llama.cpp fast lane ``:8082`` (GPU1; 08 and
`08-l-warrant-officer-v`). laptop-p16's peer rows are commented out while the
host is in repair, so the active local deployments are two single-slot local engines on server-nike (:8080 and :8082), each with its own model rows — not a two-instance same-model pair.
`least-busy` picks the deployment with the fewest in-flight requests inside an
order tier; a rank names one engine (same-order twins across engines would
answer with different models).

Weights (`weight: 65`/`35` from the retired 2026-12-01 two-host Strata pair, and
the 65/35 server-nike/laptop-p16 split) remain provenance-only comments; the
router ignores them. The earlier weighted random pick could not see queue depth
and sent work to a saturated single-slot engine while the other idled (measured
2026-12-11 p50 132 s, p95 273 s with both slots busy). `least-busy` fixed that.

LiteLLM's cross-rank cascade is the external `fallbacks` map, and it runs for
any failing model group: order levels are a separate mechanism that only
prepends intra-group order retries ahead of it when a rank spans more than one
order tier. On the primary the local ranks have a single order tier on the
active server-nike row, so the intra-rank shuffle is inert; the cross-rank
fallback chain (`11 -> 10 -> 08`, `04 -> 08`, `11-v -> 08-v`, and since
2026-12-28 the reverse vision edge `08-v -> 11-v` — a bounded cycle, see the
"Local model policy" fallback rules) is what remains. (litellm 1.86.0,
`async_function_with_fallbacks_common_utils` in the router source.)

The proxy `After=` `user@1000.service` so it waits for the user manager,
within which `strata.service` / `qwen4-fast.service` run (same unit ordering on
server-nike and laptop-p16). `Wants=`, not `Requires=`, so the proxy still boots
if the user manager is absent. PostgreSQL is local to each proxy host and only
that host's proxy talks to it. It stores the virtual-key/spend schema the admin
UI needs; it is not exposed on the network.

Unsloth Studio stays reachable from its host's proxy on loopback
(`127.0.0.1:8888/v1`) for one deployment only: 04-l-sergeant's order-2 Nemotron
fallback, which answers when the resident Strata engine is absent. The direct
`unsloth` provider in `users/opencode.nix` uses the same loopback URL, so a
host with a local Studio reaches its own. From hosts without one, the
server-nike Studio endpoint
(`http://server-nike:8888/v1`) carries the System One MCP
and tools that need a Studio-native id.

**Why the local tiers split across two models (2026-12-27).** server-nike's
second GPU held Qwen4-35B-A3B from 2026-12-27: Qwen4 is the fast mechanical/
drafting/prose/fix lane and NemoChonk is the deep reasoning/formal/science/
adversarial/language-accuracy lane. Neither model can be resident on the other
GPU at the same time, so each rank names its engine explicitly: 04/10/11 →
Strata :8080 (NemoChonk); 08 → qwen4-fast :8082 (Qwen4). A rank does not twin
across engines because the two ports serve different models. See
`docs/ai-ranks.md` ("Local models") for the measured capability tradeoff.

### Local model policy

One resident Strata model per instance serves the whole local stack; the Studio
Nemotron is 04-l-sergeant's last-resort tier:

| Local model | Role |
| --- | --- |
| `nemochonk-gsq-rco-iq3_s` (NemoChonk GSQ-RCO-IQ3_S, served by Strata on **server-nike :8080** since 2026-12-25; laptop-p16 in repair since 2026-12-22) | 04-l-sergeant order 1, 10-l-second-lieutenant, 11-l-lieutenant / 11-l-lieutenant-v — deep local engine; laptop-p16 loopback rows are commented out while in repair |
| `qwen4-35b-a3b` (Qwen4-35B-A3B UD-IQ4_XS, llama.cpp MTP + MoE cache on **server-nike :8082**, 2026-12-27) | 08-l-warrant-officer / 08-l-warrant-officer-v — fast local lane; single deployment on GPU1; multimodal `--mmproj`; quality tradeoff vs NemoChonk (GPQA -3.6, LiveCodeBench -17, agentic weaker) |
| `swift-1.5-iq3_s` / `swift-1.5-iq3_xxs` (legacy ids the Strata rows still send) | not Strata catalog ids: the resident NemoChonk engine answers them. The per-host quant split they encoded ended with the model move — no host reserves a hugepage pool now (docs/ai-ranks.md, "Local models"). The Qwen4 fast-lane row sends its real alias `qwen4-35b-a3b` |
| `unsloth/NVIDIA-Nemotron-3.5-Bolt-E4B-GGUF` (Unsloth Studio) | 04-l-sergeant order 2 — only when the Strata engine cannot answer |

**How the local rows work now.** Each local rank carries the single active
server-nike loopback deployment for its engine (`max_parallel_requests: 1`):
04/10/11 point at Strata :8080 (NemoChonk), 08 points at qwen4-fast :8082
(Qwen4). While laptop-p16 is in repair its same-rank peer rows are commented
out; a failure on the active row triggers the rank's cross-rank fallback chain.
`stream_timeout` on the Strata rows (1800 s in the current file) covers the
engine's lazy load and compaction-window prefill; the Qwen4 row uses the same
long budget. Both engines are single-slot and sequential-only; there is no free
parallel-safe rank.

The rest of the Studio library (`unsloth/Qwen3.6-35B-A3B-MTP-GGUF` and the
older entries: translation, OCR, LFM2.5, Qwythos, Swift-Bonsai, Qwen3.5-9B,
Qwen3.8-9B-Distill, LFM3-Omni) stays outside the proxy. Add a Studio model back
only when a real task needs it, together with its served context window.

## Rank ladder

`config.yaml` is generated by `services/litellm-proxy.nix`; the table mirrors
its `model_list`.

Rank names have the form `<rank-number>-<l|r>-<rank>[-v]`:

- The two-digit number is the slot's position in the ladder from 1 (`soldat`)
  to 19 (`General`), padded so model pickers sort in rank order. Reserved slots
  keep their numbers.
- `l` is a local model (weights run on the fleet: Strata :8080, the Qwen4 llama.cpp fast lane :8082, Studio); `r` is a
  remote paid API (Z.ai, Kimi, DeepSeek, CheaperInference).
- `-v` is the vision sibling and keeps the parent rank's number and letter.
- A name holds one locality class; no deployment mix and no fallback edge
  crosses `l`/`r`.
- Explicit model ids (`k3`, `glm-5.3`, ...) are not rank names and carry no
  prefix.

| Rank | Proxy name | Deployments (order) | Context | Notes |
| --- | --- | --- | --- | --- |
| 04-l-sergeant (OR-4) | `04-l-sergeant` | 1: `swift-1.5` @ Strata/NemoChonk :8080 (server-nike; p16 row commented while in repair) · 2: Nemotron @ Studio | 262144 / 128256 | `temperature: 0.1`, 3600s timeout / 1800s stream, order 2 is last resort; legacy utility rank; fails over to `08-l-warrant-officer` |
| 08-l-warrant-officer (OR-8) | `08-l-warrant-officer` | `qwen4-35b-a3b` @ qwen4-fast llama.cpp :8082 (server-nike) | 262144 | **default**; fast local lane (MTP + MoE cache); low effort; no cloud deployment |
| 08-l-warrant-officer-v | `08-l-warrant-officer-v` | same deployment as `08-l-warrant-officer` | 262144 | the `-v` slot exposes Qwen4 vision (`--mmproj`, live `/props` modalities vision+video) |
| 10-l-second-lieutenant (OF-1a) | `10-l-second-lieutenant` | `swift-1.5` @ Strata/NemoChonk :8080 | 262144 | legacy low-effort language tier |
| 11-l-lieutenant (OF-1b) | `11-l-lieutenant` | `swift-1.5` @ Strata/NemoChonk :8080 | 262144 | deep-reasoning rank; 262144 is the served window (`--max-context`, live `n_ctx`), not the model's native 1M |
| 11-l-lieutenant-v | `11-l-lieutenant-v` | same deployment as `11-l-lieutenant` | 262144 | same model; the `-v` slot carries vision |
| 12-r-captain (OF-2) | `12-r-captain` | `deepseek-flash` @ DeepSeek | 1048576 | pay-per-token, explicit; cost-mapped |
| 12-r-captain-v | `12-r-captain-v` | `deepseek-flash` @ DeepSeek | 1048576 | image input per `GET /v1/models` |
| 13-r-captain-commandant (OF-3) | `13-r-captain-commandant` | 1: `glm-5-turbo` @ Z.AI · 2: `deepseek-v4-pro` @ DeepSeek | 200000 / 1048576 | subscription first; both text-only, no `-v` |
| 14-r-major (OF-4) | `14-r-major` | 1: `kimi-for-coding` @ Kimi · 2: `glm-5.3-flash` @ Z.AI · 3: `deepseek-v4-pro` @ DeepSeek | 1048576 / 1000000 / 1048576 | text-only by contract (all three deployments image-capable; images go to `14-r-major-v`) |
| 14-r-major-v | `14-r-major-v` | 1: `kimi-for-coding` @ Kimi · 2: `glm-5.3-flash` @ Z.AI | 1048576 / 1000000 | K2.8 per docs + live endpoint metadata (see Vision verification); the Z.ai row is the 3×-quota fallback |
| 15-r-lieutenant-colonel (OF-5) | `15-r-lieutenant-colonel` | 1: `glm-5.3` @ Z.AI · 2: `k3` @ Kimi · 3: `k3-256k` @ Kimi | 1000000 / 1048576 / 262144 | frontier tier, all subscription |
| 15-r-lieutenant-colonel-v (OF-5) | `15-r-lieutenant-colonel-v` | 1: `k3` · 2: `k3-256k` @ Kimi | 1048576 / 262144 | `glm-5.3` absent (text-only model); K3 line per model table + live metadata, third-party pixel tests OK; through-proxy test is the remaining TODO |
| 16-r-brigadier-general (OF-6) | `16-r-brigadier-general` | `k3.1-pro` @ Kimi | 1048576 | thinking-only; proxy pins `reasoning_effort: high` |
| 16-r-brigadier-general-v | `16-r-brigadier-general-v` | `k3.1-pro` @ Kimi | 1048576 | model table image+video; live pixel test 2026-11-17 OK; through-proxy test is the remaining TODO |

Every ranked model also has an **explicit model name**, spelled exactly like the
upstream id — one name, one deployment, no failover in or out:

| Proxy name (= the upstream id) | Backend |
| --- | --- |
| `k3.1-pro` · `k3` · `k3-256k` · `kimi-for-coding` | Kimi |
| `glm-5.3` · `glm-5.3-flash` · `glm-5-turbo` | Z.AI Coding Plan |
| `deepseek-flash` · `deepseek-v4-pro` | DeepSeek direct |

Unranked pay-as-you-go (explicit selection only, never auto-fallback) is
**CheaperInference only** — the reseller's OpenAI/Anthropic catalogue plus the
cash twin of the Coding Plan's GLM-5.3:

| Proxy name | Backend |
| --- | --- |
| `deepseek-v4.1-flash` | CheaperInference |
| `gpt-5.6-luna` | CheaperInference |
| `claude-sonnet-5.5` | CheaperInference |
| `claude-opus-5.5` | CheaperInference |
| `glm-5.3-payg` | CheaperInference pay-per-token (upstream id `glm-5.3`; proxy alias `-payg` so the plan id `glm-5.3` stays the subscription; direct provider uses `glm-5.3`) |

Asking for an explicit name lands on that single deployment: no local Strata
failover, no cross-rank fallback in or out.

## Routing behavior

- **Priority is `litellm_params.order`**, not weights. Lower order is tried
  first; `least-busy` picks inside the current order tier by in-flight count.
  No `rpm` or `tpm` knobs are used. `weight:` sits on the Strata rows for
  provenance (65 / 35, measured throughput) and does not select a deployment —
  measured 2026-12-11, a weighted lottery over two single-slot engines sent
  work to the saturated one while the other idled.
- **Intra-rank failover** is a same-`model_name` deployment list. The router
  retries within the tier, then moves to the next order tier. A name holds one
  locality class (`12-r-captain` remote, `11-l-lieutenant` local): inside an
  `-r-` name the order is subscription → pay-per-token; inside an `-l-` name it
  is primary local engine → fallback local engine. No name and no fallback edge
  crosses the local/remote boundary.
- **Cross-rank fallbacks stay inside the free local stack**:
  `11-l-lieutenant → 10-l-second-lieutenant → 08-l-warrant-officer`,
  `04-l-sergeant → 08-l-warrant-officer`, and the vision pair
  `11-l-lieutenant-v ⇄ 08-l-warrant-officer-v` (the reverse edge added
  2026-12-28: the Qwen4 fast lane fails a large image inside a long prompt —
  llama.cpp mtmd chunk decode under MTP speculative decoding — so deep vision
  work promotes to NemoChonk instead of surfacing a 500; the cycle is bounded
  by LiteLLM's fallback-depth cap, worst case three attempts). The 04 edge
  exists because the sergeant's local engines may be absent (its Studio
  backend on desktop-leto stops while games or Steam use the GPU). Paid ranks (`12-r-captain`,
  `12-r-captain-v`, `13-r-captain-commandant`, `14-r-major`, `14-r-major-v`, `15-r-lieutenant-colonel`,
  `15-r-lieutenant-colonel-v`, `16-r-brigadier-general`, `16-r-brigadier-general-v`) and every
  explicit model id have no fallback in or out: silent cost escalation is
  worse than a visible error.
- **The pre-call context check enforces each deployment's window.** The Strata
  rows now advertise `max_input_tokens: 262144` (the window `strata launch`
  writes and the engine reports as `n_ctx`). The check therefore only separates
  the smaller paid rows (200K `glm-5-turbo`, 262K `k3-256k`) from the 1M rows.
  Above 262144 tokens no free local deployment can hold the prompt.
- **Reasoning effort and thinking budget are rank properties.** The local
  rows (Strata and the Qwen4 fast lane) carry `reasoning_effort` and a
  `reasoning_budget_tokens` ceiling per rank; the policy, the measured dial and the `drop_params` trap live in
  `docs/ai-ranks.md`, "Reasoning effort and thinking budget". Three facts a
  maintainer needs here:
  - `drop_params: true` removes any parameter LiteLLM does not associate with
    the model. For an unknown id such as `swift-1.5-iq3_xxs` that silently
    kills `reasoning_effort`; the escape hatch is `allowed_openai_params`, and
    every local row that pins a level lists it. `reasoning_budget_tokens` needs
    no allowlist: it is not an OpenAI parameter, so it rides `extra_body`.
  - Strata's NemoChonk deployment defaults to `high` when nothing is pinned
    (serve takes the run config's `reasoning_effort`, high by default;
    `terminal/serve/server.py`, pinned v0.2.45), so every local row pins
    `low` explicitly — the 2026-12-26 probe (docs/ai-ranks.md, "Reasoning
    effort and thinking budget") shows identical answers at every level at
    ~1x/1.8x/2.6x the thinking. The level is a **default**; the budget is a
    **ceiling**.
  - The caller's parameters win over the deployment's (`litellm/router.py`:
    `{**litellm_params, …, **kwargs}`), so a client can override a rank's level
    while the row's budget still applies.

- **Vision lives on `-v` ranks**: the ladder ranks whose deployments see images
  get a `-v` sibling serving the same deployment (`08-l-warrant-officer-v` =
  Qwen4-35B-A3B with `--mmproj` on llama.cpp :8082, live `/props` modalities
  vision+video, model card text/image/video; `11-l-lieutenant-v` = NemoChonk on
  Strata :8080 with the Pixtral vision tower, live `GET /v1/models`
  `input_modalities: [text, image]`, a 64x64 solid-red probe answered correctly
  (1x1 was inconclusive); legacy Strata tiers stay text-only by contract). Paid
  vision slots: `12-r-captain-v` (deepseek-flash, provider-spec modality),
  `14-r-major-v` (1: kimi-for-coding → 2: glm-5.3-flash — K2.8 is image-capable per
  Kimi's model table + live endpoint metadata + third-party pixel tests,
  glm-5.3-flash is Z.ai's documented multimodal line),
  `15-r-lieutenant-colonel-v` (k3 / k3-256k, model table + live
  `GET /coding/v1/models` metadata), `16-r-brigadier-general-v` (k3.1-pro, model
  table + live pixel test 2026-11-17). `13-r-captain-commandant` has no `-v` sibling: both of
  its models are text-only. A plain rank is text-only by contract, so its
  model can be swapped freely and no caller expects vision from it. LiteLLM
  does **no** vision filtering (verified in 1.86.0: no pre-call check inspects
  message content), so an image reaches whatever deployment the router picks —
  which is why every deployment behind a `-v` name is vision-capable (see
  docs/ai-ranks.md "Vision verification" for what is verified vs provider-spec),
  and why opencode/pi only send images to attachment-capable names in the
  first place. The vision cascade is the two-way pair
  `11-l-lieutenant-v ⇄ 08-l-warrant-officer-v` (the reverse edge added
  2026-12-28; a bounded cycle — see the fallback rules) and never leaves the
  `-v` ladder; paid `-v` ranks do not cascade at all.
- **Pre-call checks** drop deployments whose `max_input_tokens` is below the
  prompt length before a provider call, so a 300K prompt skips the 200K
  (`glm-5-turbo`) / 262K (`k3-256k`) deployments without burning quota.
- **Session affinity** pins a conversation to the deployment that served its
  first request when the client sends a session id. No-op for clients that do
  not; a cooled-down pin falls through to healthy deployments.
- **Fast cooldown**: `allowed_fails: 1` and `cooldown_time: 5` mean one failure
  parks a deployment for five seconds, so a quota-exhausted subscription costs
  at most one probe per cycle.

## Retries and timeouts

Per deployment:

- `timeout` — full request budget.
- `stream_timeout` — first-token / inactivity budget for streaming.
- `num_retries` — deployment-level retries before the router moves on.

Proxy-wide: `litellm_settings.request_timeout: 600`, router `num_retries: 2`,
`max_fallbacks: 2`. `drop_params: true` keeps local GGUF backends from
rejecting provider-specific fields they do not understand.

## Cost tracking

LiteLLM prices a deployment from its cost map by provider/model. The standing
stack and every subscription deployment are explicitly zero-cost:

- local Strata / Studio deployments: hardware, no per-token charge;
- subscription deployments (`13-r-captain-commandant`'s Z.ai row, `14-r-major`,
  `14-r-major-v`, `15-r-lieutenant-colonel`, `15-r-lieutenant-colonel-v`,
  `16-r-brigadier-general`, `16-r-brigadier-general-v`, and the Kimi / Z.ai explicit
  ids): quota, not tokens;
- Hetzner Inference was removed from this stack on 2026-12-16 (the free
  experiment ended and its Qwen models were retired).

The DeepSeek rows (`12-r-captain` / `12-r-captain-v`, `13-r-captain-commandant`'s cash row,
`14-r-major`'s order-3 row, and the `deepseek-flash` / `deepseek-v4-pro` explicit
ids) have cost-map rows, so they are priced normally. `gpt-5.6-luna` likewise.
The other CheaperInference rows (`deepseek-v4.1-flash`, `claude-sonnet-5.5`,
`claude-opus-5.5`, `glm-5.3-payg`) have no upstream row in LiteLLM 1.86.0, so
they are pinned to zero with a TODO until the discounted rates are known.

Spend, virtual keys, budgets and the admin UI live in PostgreSQL 18 on each
proxy host (`services/postgresql.nix`, dedicated `litellm` role/database).
The proxy applies the Prisma schema with `prisma db push` on startup, so a
fresh cluster is usable without a manual migration step. `StateDirectory =
"litellm"` also keeps the writable, pre-restructured admin UI under
`/var/lib/litellm/ui`.

DeepSeek off-peak pricing is not enabled yet. The config carries the commented
shape (`model_info.off_peak_pricing` with `hours_utc` and half-rate costs); fill
it from the DeepSeek price sheet before relying on spend reports for the paid
DeepSeek rows.

## Secrets

Backend keys and the proxy master key live in the existing
`secrets/opencode-keys.env.age` agenix secret. Its `OPENAI_API_KEYS` JSON maps
each base URL to a key; see `services/secrets-README.md`.

The store never contains a key. `litellm-proxy-env.service` (root oneshot):

1. reads `/etc/secrets/opencode-keys.env`;
2. writes `/run/litellm-proxy.env` (0600 root) with one `LITELLM_*` variable
   per backend key.

The proxy unit sets `EnvironmentFile=/run/litellm-proxy.env`, so every
`LITELLM_*` variable is exported to the LiteLLM process, and the store config
references them through LiteLLM's `os.environ/VAR` resolver. No secret is ever
written into the Nix store or into a second config file. The home-manager
(CachyOS) unit writes `%t/litellm-proxy.env`
(`$XDG_RUNTIME_DIR/litellm-proxy.env`, mode 0600) instead of `/tmp`, so
`systemd-tmpfiles` cannot remove the env file while the proxy runs.

The same secret entry under `http://server-nike:4000/v1` is
the master key. `setupOpenCodeKeys` materializes it as
`~/.config/opencode/keys/litellm-proxy.key`; clients and gateway therefore
always agree.

The database role password is a separate agenix secret,
`secrets/litellm-db-password.age`, mounted at
`/run/agenix/litellm-db-password`; `litellm-proxy-env.service` reads it and
writes `DATABASE_URL=postgresql://litellm:...@127.0.0.1:5432/litellm` into the
env file. `services/postgresql.nix` creates the `litellm` role/database only
when the proxy is enabled.

Rotating a key:

1. update `secrets/opencode-keys.env.age` and commit it;
2. `sudo nixos-rebuild switch --flake .` on every proxy host (server-nike;
   laptop-p16 when it is back from repair);
3. `litellm-proxy-env.service` rewrites `/run/litellm-proxy.env` and
   `PartOf=` restarts the proxy.

## Client wiring (`users/opencode.nix`)

opencode and pi have the rank gateway as their primary provider (the example
shows the loopback URL that server-nike and laptop-p16 build; every other host
builds the server-nike Tailscale URL — see `proxyBaseURL` in
`users/opencode.nix`):

```json
{
  "proxy": {
    "package": "aisdk:@ai-sdk/openai-compatible",
    "settings": {
      "baseURL": "http://127.0.0.1:4000/v1",
      "apiKey": "{file:~/.config/opencode/keys/litellm-proxy.key}"
    },
    "models": {
      "08-l-warrant-officer": { "name": "08-l-warrant-officer — default model (fast local Qwen4)", "limit": { "context": 262144, "output": 32768 } },
      "11-l-lieutenant": { "name": "11-l-lieutenant — deep reasoning (low effort; depth on request)", "limit": { "context": 262144, "output": 65536 } },
      "04-l-sergeant": { "name": "04-l-sergeant — fast executor", "limit": { "context": 262144, "output": 65536 } }
    }
  }
}
```

The full table also carries the other ranks (including every `-v` slot), the
explicit model ids of the ranked models and the unranked CheaperInference ids. The client table only holds display names, the
researched context/output limits (opencode compacts at `limit.context`) and the
modality flags consumed by pi. Routing and deployment metadata live in the
proxy config; keep the two in step when adding a model.

**Display names.** Keep the two name classes separate. A rank card's display
name never names a model. A model card's display name never names a rank.
Harnesses search the model list on the id and the display name, so a mixed
name returns the wrong entries: a search for `Warrant` must return only the
warrant ranks, and a search for `Kimi` only the Kimi model cards. The
rank-to-model mapping stays in `config.yaml` and `docs/ai-ranks.md`, where a
model swap updates it in one place.

**Direct providers (the no-gateway path).** One extra provider per backend
lets the harnesses use the subscription and other models without LiteLLM, so
an outage of server-nike, the `litellm-proxy` unit or the Tailscale path does
not leave them without a model:

| provider | base URL | credential |
|---|---|---|
| `zai` | `https://api.z.ai/api/coding/paas/v4` | `zai.key` |
| `kimi` | `https://api.kimi.com/coding/v1` | `kimi.key` |
| `deepseek` | `https://api.deepseek.com` | `deepseek.key` |
| `cheaperinference` | `https://api.cheaperinference.com/v1` | `cheaperinference.key` |
| `strata-nike` / `strata-p16` | the two Strata engines, port 8080 (`strata-p16` exists only on laptop-p16 itself while that host is in repair). Since 2026-12-27 server-nike's :8082 is the Qwen4-35B fast lane (`qwen4-fast`, llama.cpp + MTP), which the proxy serves as the `08-l-warrant-officer` rank; the direct providers below pin :8080 | literal `strata` (the STRATA_API_KEY default) |
| `unsloth` | `http://127.0.0.1:8888/v1` (the local Studio; keyless-localhost, shared key) | `unsloth.key` |

Every direct provider reuses the model cards of the proxy table (one card per
model in `users/opencode.nix`, grouped per backend), so display names, limits
and modality flags cannot drift between the two paths. The Qwen4 fast lane has
no direct provider (proxy-only, reached through `08-l-warrant-officer[-v]`). Selection is explicit:
neither opencode nor pi fails over across providers, so when the gateway is
down, pick a direct model (for example `zai/glm-5.3`, `kimi/k3.1-pro` or
`strata-p16/swift-1.5-iq3_xxs`). A direct call draws the same quota or
billing that the proxy's deployment of the same backend draws.

`model` defaults to `proxy/08-l-warrant-officer` on every host. pi reads the same
provider set from `~/.pi/agent/models.json`, generated from the same Nix
table, with `apiKey: "!cat ~/.config/opencode/keys/<name>.key"` (literal
keys, such as Strata's `strata`, pass through unchanged).

hermes (all users, `users/opencode.nix`) is wired through the same shared
provider table: its `providers` dict carries `proxy` plus every direct backend
(`zai-coding`, `kimi-code`, `deepseek`, `cheaperinference`, and the local
engines on inference hosts), each with its full configured model list and
`key_env`. `writeHermesEnv` upserts the same keys into `~/.hermes/.env` from
the shared key source. The other AI tools use one shared provider table too:
Freehand (`~/.freehand/config.json` + `auth.json`), Dial (`~/.dial/config.toml`),
Magpie (`~/.config/magpie/providers.json`), and DeepSeek Harness
(`~/.dsh/cordis.patch.yml` + `~/.dsh/.env`). They all route through the gateway
and keep the direct providers available.

## Deployment

`services/litellm-proxy.nix` is enabled from
`hosts/server-nike/server-nike.nix` and `hosts/laptop-p16/laptop-p16.nix`;
both hosts import `services/postgresql.nix` and open `tcp/4000` via
`lib.privateNetRules`. There is no Docker container and no separate compose
file. The units are:

- `litellm-proxy-env.service` — root oneshot, derives `/run/litellm-proxy.env`
  from agenix (backend keys + `DATABASE_URL`);
- `litellm-proxy-ui.service` — root oneshot, copies the packaged admin UI to
  `/var/lib/litellm/ui` and pre-restructures extensionless routes
  (`login.html` -> `login/index.html`);
- `litellm-proxy.service` — runs `${pkgs.litellm}/bin/litellm` with
  `--use_prisma_db_push`, `Restart = always`, `PartOf =
  litellm-proxy-env.service`.

**Restart cost.** Two things dominate a restart. First, the Python import of
`litellm.proxy.proxy_server` (~13 s warm; measured 2026-11-23) plus the Prisma
CLI check `--use_prisma_db_push` runs on every start. Second, uvicorn's
graceful shutdown waits for open connections: agent clients pin idle keep-alive
connections, so the process sat in "Waiting for connections to close" until the
default 90 s `TimeoutStopSec` expired (SIGTERM 08:08:06, SIGKILL 08:09:37 at
the 2026-11-23 switch). The unit now sets `TimeoutStopSec = 20s`, so in-flight
requests get 20 s and the cgroup is killed after that — a switch no longer pays
the 90 s stall before the new instance starts importing. The import itself is
the floor; the store ships bytecode caches, so there is no compile step to
recover.

The Python Prisma client is generated at build time (`litellm-prisma-python`)
and a read-only Prisma CLI cache (`litellm-prisma-cli`) is wired through
`PRISMA_*` environment variables, so neither `prisma generate` nor engine
downloads happen at runtime. The first proxy start applies the schema with
`prisma db push`; later starts only verify it.

## Admin UI

```
http://server-nike:4000/ui/
```

Login with username `admin` and the proxy master key (the same value as
`~/.config/opencode/keys/litellm-proxy.key`). The UI is backed by the local
PostgreSQL database, so virtual keys, budgets, spend logs and request history
are live. `/ui/login` works because `litellm-proxy-ui.service` pre-restructures
the exported HTML routes; `/ui/login.html` is not needed.

## Operations

Health and model list:

```sh
KEY=$(sudo cat /etc/secrets/opencode-keys.env | python3 -c 'import json,sys; print(json.loads(sys.stdin.read().split("=",1)[1])["http://server-nike:4000/v1"])')
curl -s http://127.0.0.1:4000/health/liveliness
curl -s -H "Authorization: Bearer $KEY" http://127.0.0.1:4000/v1/models
```

Completion smoke test (local rank):

```sh
curl -s -X POST \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"model":"04-l-sergeant","messages":[{"role":"user","content":"Say hi"}],"max_tokens":5}' \
  http://127.0.0.1:4000/v1/chat/completions
```

Logs and spend:

```sh
journalctl -u litellm-proxy -f
journalctl -u litellm-proxy-env -n 20
```

Adding a model: add the deployment to `services/litellm-proxy.nix`, add the
model card to the backend's shared card group in `users/opencode.nix` (it
then appears on the gateway and on that backend's direct provider), commit,
switch on each proxy host (server-nike; laptop-p16 when it is back from
repair), then run the health + completion checks. Name the card `<model id> @ <backend> (<cost class>)`; do
not put a rank name in it (see **Display names** above). For a local model,
confirm its id and served context first: `GET http://127.0.0.1:8080/v1/models`
for Strata, `GET http://127.0.0.1:8888/api/inference/models` for Studio.

## References

- Routing / load balancing: <https://docs.litellm.ai/docs/routing>
- Reliability / fallbacks / retries: <https://docs.litellm.ai/docs/proxy/reliability>
- Timeouts: <https://docs.litellm.ai/docs/proxy/timeout>
- Custom pricing: <https://docs.litellm.ai/docs/proxy/custom_pricing>
- Off-peak pricing: <https://docs.litellm.ai/docs/proxy/off_peak_pricing>
- Virtual keys: <https://docs.litellm.ai/docs/proxy/virtual_keys>
- Cost tracking: <https://docs.litellm.ai/docs/proxy/cost_tracking>
- Admin UI: <https://docs.litellm.ai/docs/proxy/ui>
