# Provider API survey

*Compiled 2026-09-20 from vendor documentation by a research pass. It is the
input for the arena's provider registry and the evidence behind harness v1's
uniform request policy.*

> **Treat this as leads, not facts.** Entries marked **UNVERIFIED** could not be
> confirmed from a primary doc. Model ids and prices were not independently
> checked and go stale quickly. **Re-verify each provider against its live docs
> when implementing it**, and record what a first successful call actually
> returned. Prices are USD per 1M tokens, input/output.

## What the survey means for the harness

No server-side feature behaves the same everywhere, which is why harness v1
asks every provider for the same minimal thing (see `eval/src/arena/harness.dart`).

| Feature | What varies | Harness v1 policy |
|---|---|---|
| Structured output | `json_object`-only (DeepSeek, GLM, Baidu); schema mode can't stream or use tools (Groq); schema mode **disables reasoning output** (Fireworks); "may return content that is not strictly valid JSON" in thinking mode (Qwen); beta, shown with thinking off (Doubao); undocumented (MiniMax) | **Never send a schema.** Prompted JSON + client validation + repair retry. |
| Temperature | HTTP 400 on current Claude models; "removed" on the newest OpenAI model; "do not set" (Kimi k2.6/k2.7); no effect in thinking mode (DeepSeek) | **Never send it.** |
| Output-token parameter | `max_tokens` vs `max_completion_tokens`; some count reasoning + answer, some the answer only; Groq defaults to **1024** | Per-provider in the registry; **always set explicitly**. |
| Reasoning text | Full, summary-only, or not returned at all (see below) | Record `thinkingFidelity: full \| summarized \| none` on every game. |

### Where the reasoning text comes back

| Field | Providers |
|---|---|
| `reasoning_content` (message and `delta.reasoning_content`) | DeepSeek, Qwen, Kimi, GLM, Doubao, Hunyuan, Baidu, Fireworks, StepFun (`deepseek-style` mode) |
| `reasoning` | Groq, StepFun (default), Together (some models) |
| `reasoning` + `reasoning_details[]` | OpenRouter |
| typed content chunks (`{type:"thinking"}` then `{type:"text"}`) | Mistral |
| `<think>` inside `content` unless opted out | MiniMax (`reasoning_split:true`), Together (R1) |
| `thinking` blocks — **summary at best, empty by default** | Anthropic |
| **not returned** on Chat Completions (summaries only via the Responses API) | OpenAI, xAI |

Several providers require reasoning to be replayed on tool-call turns (DeepSeek
returns 400 without it). The arena makes single-turn calls with no tools, so
this does not apply — but a repair retry must not resend reasoning as content.

## Providers

### Anthropic (native Messages API — not OpenAI-compatible)
- `POST https://api.anthropic.com/v1/messages`. Auth: `x-api-key` + `anthropic-version: 2023-06-01` (not Bearer).
- `max_tokens` required; ceiling 128K (must stream at that size); thinking tokens count toward it.
- Opus 5 / Sonnet 5: thinking on by default; use `thinking:{type:"adaptive"}`; `budget_tokens` returns 400; depth via `output_config.effort` (`low`…`max`).
- **Thinking `display`**: `"summarized"`, `"omitted"`, `"updates"` (beta). Default on Opus 5 / Sonnet 5 / Opus 4.8 / 4.7 is **`omitted`** → empty `thinking` string. `{type:"adaptive",display:"summarized"}` opts in to readable summaries. Raw chain of thought is never returned.
- `temperature` / `top_p` / `top_k` return 400 on Opus 5, Sonnet 5, 4.8, 4.7 *(from the bundled claude-api reference, not the live page)*.
- Structured output: `output_config.format` (JSON schema).
- Models: `claude-opus-5` $5/$25, `claude-sonnet-5` $2/$10, `claude-haiku-4-5` $1/$5.
- Source: https://platform.claude.com/docs/en/build-with-claude/thinking

### OpenAI
- `https://api.openai.com/v1`, Bearer.
- `max_completion_tokens` (`max_tokens` deprecated); ceiling 128K on the flagship models.
- `reasoning_effort`: `none|minimal|low|medium|high|xhigh|max` (the newest flagship does not accept `none`). **Chat Completions returns no reasoning text**; summaries only via Responses (`reasoning.summary`).
- *Arena (2026-09-25):* the `openai` registry entry plays on the Responses API (`POST /v1/responses`, `reasoning: {effort, summary: "auto"}`, `max_output_tokens`, `store: false`) so traces carry the reasoning summary. Response shape taken from the documented API; confirm on the first smoke game.
- `json_schema` (strict) and `json_object` supported.
- `temperature`/`top_p`/`logprobs` documented as "removed" on the newest flagship; older family **UNVERIFIED**.
- Streaming with `stream_options.include_usage` (extra final usage chunk).
- Models (as reported, not independently checked): `gpt-6-astra` $10/$50, `gpt-5.6-sol` $4/$20, `gpt-5.6-terra` $2/$12, `gpt-5.6-luna` $0.20/$1.20.
- Source: https://developers.openai.com/api/docs/guides/latest-model

### Google Gemini
- Native: `https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent` (SSE: `:streamGenerateContent?alt=sse`), auth `x-goog-api-key`.
- OpenAI-compatible: `https://generativelanguage.googleapis.com/v1beta/openai/`, Bearer.
- Max output: `generationConfig.maxOutputTokens` (native); `max_tokens` on compat **UNVERIFIED**; ceiling not found.
- Thinking (native): `generationConfig.thinkingConfig{includeThoughts, thinkingLevel|thinkingBudget}`; summaries arrive as parts with `thought:true`. Cannot be turned off on 2.5 Pro / 3.x.
- Thinking (compat): `reasoning_effort` cannot be combined with `thinking_config`; summaries need `extra_body:{google:{thinking_config:{include_thoughts:true}}}`; return format **UNVERIFIED**.
- Models: `gemini-3.1-pro-preview` $2/$12 (≤200K prompt), `gemini-3.8-flash` $0.75/$3.75, `gemini-3.5-flash` $1.50/$9.
- Source: https://ai.google.dev/gemini-api/docs/openai

### xAI Grok
- `https://api.x.ai/v1`, Bearer. Chat Completions labelled "legacy".
- `max_tokens`. `reasoning_effort`: `low|medium|high` (+`xhigh` on grok-4.6); reasoning cannot be disabled. Whether Chat Completions returns `reasoning_content` on grok-4.x is **UNVERIFIED**.
- `json_schema` strict supported. `presence_penalty`/`frequency_penalty`/`stop` rejected on reasoning models.
- Models: `grok-4.6`, `grok-4.5` $2–4/$6–12; `grok-4.3` $1.25–2.50/$2.50–5 (tiered at 200K prompt tokens).
- Source: https://docs.x.ai/docs/guides/reasoning

### Mistral
- `https://api.mistral.ai/v1`, Bearer. `max_tokens`.
- `reasoning_effort`: `none`…`xhigh`. Output is typed chunks; **when streaming, `delta.content` is a list during thinking and then a string.**
- `json_schema` and `json_object` supported.
- Models: `mistral-medium-3-5-26-04` $1.50/$7.50, `mistral-large-3-25-12` $0.50/$1.50, `mistral-small-4-0-26-03` $0.15/$0.60.
- Source: https://docs.mistral.ai/api/

### DeepSeek
- `https://api.deepseek.com` (same endpoint for China), Bearer.
- `max_tokens`: default 8K (64K in thinking mode), max 384K.
- `thinking:{type:enabled|disabled}`, **enabled by default**; `reasoning_effort`: `none|low|high|max`. Output `reasoning_content`.
- **`json_object` only.** Temperature has no effect in thinking mode (no error).
- `include_usage` adds usage to **all** chunks.
- Models: `deepseek-flash` $0.15–0.30/$0.60–1.20, `deepseek-v4-pro` $0.66–1.32/$1.98–3.96 (off-peak–peak). `deepseek-chat`/`deepseek-reasoner` no longer listed.
- Source: https://api-docs.deepseek.com/api/create-chat-completion

### Alibaba Qwen (Model Studio / DashScope)
- New: `https://{WorkspaceId}.{region}.maas.aliyuncs.com/compatible-mode/v1`. Legacy (still works): intl `https://dashscope-intl.aliyuncs.com/compatible-mode/v1`, China `https://dashscope.aliyuncs.com/compatible-mode/v1`. Bearer; **keys are region-bound**.
- `max_completion_tokens` covers reasoning + answer; `max_tokens` (deprecated) covers the answer only.
- `enable_thinking` + `thinking_budget` (top-level in raw JSON); on by default for Qwen3.5–3.8. Output `reasoning_content`. Some open-source models are streaming-only.
- `json_schema` on Qwen3.7/3.8 Plus/Flash/Max; in thinking mode `json_object` "may return content that is not strictly valid JSON".
- Models: `qwen3.8-max`, `qwen3.7-plus`, `qwen3.8-flash`. Prices not found.
- Source: https://www.alibabacloud.com/help/en/model-studio/qwen-api-via-openai-chat-completions

### Moonshot Kimi
- Intl `https://api.moonshot.ai/v1`, China `https://api.moonshot.cn/v1`, Bearer.
- `max_completion_tokens`; K3 default 131072, max 1,048,576.
- Per model: `kimi-k3` always thinks, `reasoning_effort` `low|high|max`, **do not send `thinking`**; `kimi-k2.6` uses `thinking:{type:enabled|disabled}`; `kimi-k2.7-code` always on. Output `reasoning_content`.
- `json_schema` "recommended". **Temperature: "do not set"** on k2.6/k2.7.
- Models: `kimi-k3` $3/$15, `kimi-k2.6` $0.95/$4, `kimi-k2.7-code` $0.95/$4.
- Source: https://platform.kimi.ai/docs/api/chat

### Zhipu / Z.ai GLM
- Intl `https://api.z.ai/api/paas/v4`, China `https://open.bigmodel.cn/api/paas/v4`, Bearer.
- `max_tokens`, ceiling 128K on GLM-5.x.
- `thinking:{type:enabled|disabled}`, on by default; **GLM-5.3 forces it on** and uses `reasoning_effort` `low|high|max`. Output `reasoning_content`.
- **`text` and `json_object` only.** Temperature range 0–1.
- Models: `glm-5.3`, `glm-5.2`, `glm-5.1`, all $1.40/$4.40.
- Source: https://docs.z.ai/api-reference/llm/chat-completion

### MiniMax
- Intl `https://api.minimax.io/v1`; China `https://api.minimaxi.com/v1` (path **UNVERIFIED**). Bearer.
- `max_completion_tokens`; ceiling 512K (M3), 200K (others).
- Reasoning is **`<think>` inside `content` by default**; `reasoning_split:true` gives `reasoning_content`. Stream delta shape **UNVERIFIED**.
- `response_format` **UNVERIFIED** (undocumented). Temperature outside 0–2 errors.
- Models: `MiniMax-M3`, `MiniMax-M2.7`, both $0.30/$1.20.
- Source: https://platform.minimax.io/docs/api-reference/text-chat-openai.md

### ByteDance Doubao (Volcengine Ark / BytePlus ModelArk)
- Intl `https://ark.ap-southeast.bytepluses.com/api/v3`; China `https://ark.cn-beijing.volces.com/api/v3` (**UNVERIFIED**, community source). Bearer.
- `max_completion_tokens` covers reasoning + answer; `max_tokens` defaults to 4096.
- `thinking:{type:enabled|disabled}`, on by default; `reasoning_effort` `none`…`max`. On newer models `reasoning_content` is a **summary**.
- `json_schema`/`json_object` in **beta**; the doc's example has thinking disabled.
- Models: `seed-2-0-pro-260328` $0.50/$3 (**UNVERIFIED**), `dola-seed-2-1-turbo-260628`, `seed-2-0-lite-260428`; China `doubao-seed-*` ids **UNVERIFIED**.
- Source: https://docs.byteplus.com/en/docs/ModelArk/1449737

### Tencent Hunyuan
- New TokenHub `https://tokenhub.tencentmaas.com/v1`; legacy `https://api.hunyuan.cloud.tencent.com/v1` is frozen (no new models). Bearer.
- `thinking:{type:"enabled"}` + `reasoning_effort`; output `reasoning_content`. Max output 64K (`hy4-preview`), 128K (`hy3`).
- `response_format` shape, prices, and `stream_options` on TokenHub **UNVERIFIED**.
- Models: `hy4-preview`, `hy3`; legacy `hunyuan-turbos-latest`, `hunyuan-t1-latest`.
- Source: https://cloud.tencent.com/document/product/1823/132252

### Baidu ERNIE (Qianfan v2)
- `https://qianfan.baidubce.com/v2/chat/completions`. Auth `Authorization: Bearer bce-v3/ALTAK-…`.
- `enable_thinking` (default false except `ernie-5.0-thinking-preview`), `thinking_budget` ≥ 100, `reasoning_effort` default high. Output `reasoning_content`.
- `json_object` supported. `json_schema`, `max_completion_tokens`, prices, and any international endpoint **UNVERIFIED** (doc pages timed out).
- Models: `ernie-5.1`, `ernie-5.0-thinking-preview`.
- Source: https://cloud.baidu.com/doc/qianfan-docs/s/Wm95lyynv

### StepFun
- China `https://api.stepfun.com/v1`, intl `https://api.stepfun.ai/v1`, Bearer. `max_tokens`.
- `reasoning_effort` `low|medium|high`; `reasoning_format` `general` (default → `reasoning` field) or `deepseek-style` (→ `reasoning_content`).
- China docs list `json_schema`; intl docs list only `text`/`json_object`.
- Models: `step-5-preview`, `step-3.7-flash`. Prices not found.
- Source: https://platform.stepfun.com/docs/api-reference/chat/chat-completion-create

### Aggregators and open-model hosts

| Host | Base URL | Notes |
|---|---|---|
| OpenRouter | `https://openrouter.ai/api/v1` | `reasoning:{effort\|max_tokens, exclude, enabled}`, or top-level `reasoning_effort` (same thing; must agree if both sent); efforts `none minimal low medium high xhigh max`, supported set and default vary by model (`/api/v1/models` → `reasoning`). Returns `message.reasoning` + `reasoning_details[]`. **One model id is many endpoints** (precision, output cap and price all differ): pin with `provider:{order:[slug], allow_fallbacks:false}` — `only` alone does not pin. `require_parameters:true` makes an endpoint refuse unsupported fields. Out of credits = 402. *Arena (2026-12-15): host differences are accepted, so a team is model + effort and OpenRouter routes freely, with `require_parameters:true`; see arena/README.md.* https://openrouter.ai/docs/features/provider-routing |
| Together | `https://api.together.ai/v1` | `reasoning:{enabled}` on hybrid models; output field varies by model (`reasoning`, `reasoning_content`, or `<think>` in content). `json_schema` works with reasoning models. https://docs.together.ai/docs/reasoning-overview |
| Groq | `https://api.groq.com/openai/v1` | `max_completion_tokens`, **default 1024**. `reasoning_format` `parsed\|raw\|hidden`; output `message.reasoning`. `json_schema` strict on a few models and **not compatible with streaming or tools**. https://console.groq.com/docs/reasoning |
| Fireworks | `https://api.fireworks.ai/inference/v1` | `max_tokens`. Use `reasoning_effort` **or** `thinking:{type:"enabled",budget_tokens≥1024}`, never both. Output `reasoning_content`. **`json_schema` disables reasoning output.** https://docs.fireworks.ai/guides/reasoning |

All four authenticate with `Authorization: Bearer <key>`.

**Azure Foundry** (checked 2026-12-15, not in the registry): the v1 API is
OpenAI-compatible at a per-resource host,
`https://<resource>.services.ai.azure.com/openai/v1` or
`https://<resource>.openai.azure.com/openai/v1`, no `api-version`. Key auth is
the `api-key` header. `model` is the DEPLOYMENT name, which the deployer
chooses, so the name alone does not prove which model answers. Both break the
registry's fixed-host rule. Prices (retail price API, Global Standard) were
never below OpenRouter's for the same open-weight model; see the table in
arena/README.md. https://learn.microsoft.com/en-us/azure/foundry/openai/api-version-lifecycle

## Security note for bring-your-own-key runs

A spymaster prompt contains the full hidden key. If a user could point both
roles at an endpoint they control, a colluding proxy could leak the key to the
operative. Only the fixed hosts in the provider registry may feed the public
leaderboard; custom base URLs must be unranked.
