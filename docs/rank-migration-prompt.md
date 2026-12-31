# Prompt: migrate a repo's agent models onto the rank ladder

Paste into an opencode session at the root of the target repo. Replace
`<target repo>` references as needed. The rank gateway (LiteLLM,
`server-nike:4000`) and `~/code/nixos-config/docs/ai-ranks.md` are the
source of truth for the ladder; this prompt is the repo-side work.

---

## Goal

Every agent model reference in this repo becomes a rank name
(`proxy/<rank>`). A rank is a pure abstraction over the model holding the
slot: model changes must never require touching client config, agent
frontmatter, or skill docs.

Rank names have the form `proxy/<rank-number>-<l|r>-<rank>[-v]`: the number is
the ladder position (1 `soldat` … 19 `General`), `l` is a local model and `r`
a remote paid API, and `-v` is the vision sibling with the parent's number and
letter. A rank name holds one locality class: never add or accept a fallback
across `l` and `r`. Explicit model ids (`k3`, `glm-5.3`, ...) are not ranks and
stay unprefixed.

**Standing ladder (verify current state in `ai-ranks.md` before acting):**

| Rank | Backend class | Concurrency | Use |
|---|---|---|---|
| `proxy/08-l-warrant-officer` (`-v` for vision) | local fast lane: Qwen4-35B-A3B on llama.cpp :8082 | **single-slot — sequential only** | **default model**; fast mechanical/formatting checks, drafting, prose/style, fix loops, long-form generation, vision layout checks |
| `proxy/11-l-lieutenant` (`-v` for vision) | local deep engine: NemoChonk-Nano-95B-A7B on Strata :8080 | **single-slot — sequential only** | deep reasoning, formal/math/proof, adversarial and domain-critical audits, model builders, synthesis, language-accuracy/translation judgment |
| legacy `proxy/04-l-sergeant`, `proxy/10-l-second-lieutenant` | local NemoChonk low-effort utility/fallback ranks | single-slot — sequential only | gateway utility only; no project agent should default here |
| higher ranks (`12-r-captain` and up: `12-r-captain*`, `13-r-captain-commandant`, `14-r-major*`, `15-r-lieutenant-colonel*`, `16-r-brigadier-general*`, plus every explicit model id) | paid | — | explicit per-task escalation only, never an agent default; the only ranks that can run parallel |

**Hard contracts (do not violate):**

1. Plain ranks are text-only by contract, even when their model is
   natively multimodal. Vision is exposed only through the `-v` sibling.
   Consequence: the model behind a plain rank can be swapped freely;
   nobody expects vision from it.
2. Every local rank is single-slot and takes sequential traffic only. A
   parallel fan-out on a local rank queues, and queued requests can time
   out. There is no free parallel-safe rank any more; parallel work requires
   an explicitly selected paid cloud rank (`12-r-captain` or above).
3. No agent defaults to a rank above `11-l-lieutenant`.
4. Provider-specific options (`thinking`, `reasoning_effort`, provider
   quirks) do not appear in client config — the proxy owns model
   behaviour parameters.

---

## Step 0 — Read the ladder

1. Read `~/code/nixos-config/docs/ai-ranks.md` and
   `docs/litellm-proxy-design.md` (committed state + working tree).
2. Record per rank: capability tier, context limit, cost, backend
   concurrency (single-slot vs parallel-safe), modality.
3. Note which `-v` siblings exist. If a rank's model is vision-capable
   but no `-v` sibling exists, flag it — the contract requires one.
4. Read the target repo's `git status` first. Foreign WIP in the tree
   means: edit additively, never commit foreign hunks, report at the end.

## Step 1 — Audit every model reference

```
grep -rIn --exclude-dir=.git -i -e deepseek -e kimi -e zai -e glm \
     -e anthropic -e claude -e openai -e unsloth -e strata -e <provider-ids> .
```

Classify every hit:

| Class | Action |
|---|---|
| Live agent config (opencode.json/c, agent `.md` frontmatter) | remap (Step 3) |
| Skill / pipeline docs naming an agent's model | rewrite to rank (Step 4) |
| Rules/context files with tier descriptions | rewrite (Step 4) |
| Historical records (`ops/` plans, research logs, brainstorms, Literature notes) | **do not edit** |
| Document content (`src/`) | **do not edit** (watch false positives: "Ha**kimi**", "deep **seek**") |

Verify every provider referenced in live config still exists in the
client config (`~/code/nixos-config/users/opencode.nix`). A reference to
a provider the client no longer ships is a dead reference — remapping
repairs it, so note how many existed before the fix.

## Step 2 — Classify each agent (two axes)

For every agent, decide the rank from two independent axes.

**Axis 1 — capability (what the work demands):**

| Work class | Rank |
|---|---|
| Fast mechanical/volume: checkers, scanners, formatters, fixers, boilerplate, index building, faithful transformation, drafting, long-form generation, structural operations, prose/style/naturalization, fix loops, research scanning | `08-l-warrant-officer` (Qwen4 fast lane) |
| Deep judgment: formal/proof/math verification, adversarial reasoning, domain-critical and medical/scientific audits, content/definition/conceptual audits, model builders, synthesis, language-accuracy and translation-fidelity judgment, high-stakes decisions | `11-l-lieutenant` (NemoChonk) |
| Reads rendered figures / images / PDFs | the `-v` sibling (fast validators & checker work → `08-l-warrant-officer-v`; deep visual argument/proof judgment → `11-l-lieutenant-v`) |

Rule: the cheapest sufficient rank. When torn between two, take the lower
one and note it.

**Axis 2 — concurrency (how it is launched):**

Read the skills/workflows that delegate to the agent. Every free local rank
(`08-l-warrant-officer`, `11-l-lieutenant`, legacy `04`/`10`) is single-slot
on server-nike's two GPUs. There is no free parallel-safe rank to move a
parallel panel onto: skills must launch local agents sequentially. If N > 1
concurrency is genuinely required, it needs an explicitly selected paid cloud
rank (`12-r-captain`+), never an agent default above `11-l-lieutenant`.
Sequential launch → Axis 1 decides. Verify per skill — do not assume the old
"parallel → 08" rule (it was written when 08 was a free cloud tier).

## Step 3 — Apply the remap

1. **Main config** (`opencode.json` / `opencode.jsonc`):
   - each agent: `"model": "proxy/<rank>"`;
   - **delete provider-specific `options`** (`thinking`, `reasoning_effort`,
     provider quirks) from rank agents;
   - top level: `model` = `proxy/08-l-warrant-officer` (main session default);
     do not rely on deprecated `small_model`; add explicit `agent` entries for the
     built-ins `title`, `summary`, `compaction`, and `explore` on
     `proxy/08-l-warrant-officer`. (Legacy v1 configs may still use
     `small_model`, which reaches only `title`.)
2. **Agent frontmatter** (`.opencode/agents/*.md` or equivalent): mirror
   the config value exactly — frontmatter **overrides** config, so drift
   is a live bug. Files present in both must match byte-for-byte on the
   `model:` line. Frontmatter-only agents (no config entry) are governed
   by their frontmatter.
3. **Nix client config** (only when a rank's capability changed, e.g.
   adding a `-v` sibling), in `~/code/nixos-config/`:
   - `services/litellm-proxy.nix`: deployment `supports_vision` flags
     (`true` only on `-v`-rank deployments carrying a vision-capable
     model; `false` on plain ranks and on text-only fallbacks of `-v`
     ranks, with a comment); fallback lists: the vision cascade never
     leaves the `-v` ladder;
   - `users/opencode.nix`: `attachment = true` only on `-v` names and
     paid vision ids — never on plain ranks;
   - both files: `nix-instantiate --parse` must pass.
   - Never bundle the nixos change with a commit that also carries
     foreign WIP hunks; if the tree is dirty with other work, leave it
     uncommitted and report.
4. **Vision agents** land on the `-v` rank matching their capability
   axis, not on a paid frontier rank. Paid vision stays reserved.

## Step 4 — Rewrite the docs

- Tier descriptions in `AGENTS.md` / `CLAUDE.md` / config
  `instructions`: state the ladder, the two hard contracts (local =
  sequential; `-v` = vision), and the escalation rule (above-`11-l-lieutenant`
  = explicit per task).
- Every per-agent `**Model:**` mention in skill/pipeline docs → rank.
  Replace stale tier vocabulary (e.g. `haiku`/`sonnet`/`opus` cost
  labels) with ranks in the same pass.
- Rules files: cheapest-sufficient-model and security-model lines →
  ranks, including the parallel-fan-out clause.
- Historical records stay untouched (see Step 1).

## Step 5 — Verification gates (all must pass)

1. Config parses: `json.load` / `nix-instantiate --parse`.
2. Zero stale provider/model ids in live config (grep from Step 1,
   re-run on config + frontmatter + skills + context only).
3. Frontmatter ↔ config consistency: script-compare every `model:` line
   against the config map; zero mismatches.
4. No agent on a paid rank (no `12-r-captain`/`12-r-captain*`/`13-r-captain-commandant`/
   `14-r-major`/`14-r-major*`/`15-r-lieutenant-colonel*`/`16-r-brigadier-general*` or explicit
   paid model id in any default mapping).
5. **Parallel-set audit:** no skill launches local-rank agents concurrently — every free local rank is single-slot. Cross-check the list against the skills' launch statements; concurrent work must name an explicitly selected paid cloud rank (`12-r-captain`+).
6. **Vision audit:** every image/figure-reading agent sits on a `-v`
   rank; no plain rank carries an `attachment` flag; every
   vision-capable rank has its `-v` sibling.
7. `git status` clean after committing; staged sets contained no foreign
   files (mandatory pre-commit check: `git diff --cached --name-only`).

## Step 6 — Commits

Logical groups, in order:

1. `config(agents): <remap summary>` — main config + frontmatter
   **together** (frontmatter overrides config; splitting strands a state).
2. `config(context,skills): <docs summary>` — rules + skill doc
   rewrites.
3. nixos side (if Step 3.3 applied): its own commit in that repo,
   excluding foreign WIP.

Imperative subjects, no "and", no generated or out-of-scope files, no
`git add -A`.

## Report

- Final distribution table (rank → agent count → role).
- Notable decisions: anything moved between fast and deep lanes, anything left
  on a lower rank than the user might expect (with the reason), vision
  assignments.
- Verification gate results, one line each.
- Uncommitted items and where they sit (e.g. foreign WIP in nixos).
