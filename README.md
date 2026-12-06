# fasfas-proxy

## The `/rp/v1` prefix (raw prompt)

The gateway's clean prefix answers the same API as `/v1` without prepending its own
system prompt — the injected "built-in skills" block that the `/v1` route always adds,
which measured ~4800 prompt tokens on an empty probe (2026-12-04). `UPSTREAM_DEFAULT`
therefore points at `https://ai.coffeevps.com/rp/v1`, and `FASFAS_PROXY_UPSTREAM` is
only needed to point somewhere else.

Requests to `.../rp/v1/...` are forwarded verbatim on that base, and this proxy inserts
no style override of its own on that route — only rate limiting, key pooling, fallbacks
and usage accounting still apply. When the upstream is overridden back to `/v1`, the
`/rp/...` path still bypasses the rebuild and reaches the rp base on the same host.

Note the two prefixes are backends, not mirrors: a model can answer on one and not the
other. Check both `/v1/models` and `/rp/v1/models` before pointing an agent at a
specific pair (qwen-4-35b-a3b and amazon-ergo failed on rp while glm-5.3-flash,
glm-5.3, stepfun-5 and kimi-k3.1-pro answered there on 2026-12-06).

An OpenCode V2 plugin (and standalone daemon) that sits between OpenCode and an
OpenAI-compatible gateway and makes it behave: **per-model rate limiting**, an
**overflow spill** when the scarce model is saturated, and a **compaction
fallback**. Everything else is a transparent passthrough — the inbound
`authorization` header is forwarded unchanged and the request body (including the
model id) goes upstream byte-exact, images included.

No credentials are stored in this repository.

## Why

The gateway enforces a hard cap **per model** and answers `429` when a turn
bursts past it, which happens constantly with subagents, retries and parallel
tool calls:

```json
{"error":{"code":"rate_limit_exceeded",
  "message":"sonnet-5.5 request limit reached (6 requests per minute). Try again in 49s.",
  "param":"model","type":"rate_limit_error"}}
```

OpenCode surfaces that as a failed turn. The proxy reads the limit out of that
message and paces requests locally instead, so the cap is never reached.

Two smaller jobs ride along: a model that is saturated can spill to a fallback
instead of queueing, and a compaction summary that the provider blocks is re-run
on a different model instead of killing the turn.

## Models

Chat models live on the gateway (2026-12-04). Requests and tokens are **per key**:

| Model | Context | Output | Req/min | Tok/min |
| --- | --- | --- | --- | --- |
| `amazon-ergo` | 1,048,576 | 65,536 | 20 | 10,000,000 |
| `deepseek-v4.1-flash` | 200,000 | 65,536 | 20 | 10,000,000 |
| `gemini-3.5-flash-lite` | 1,048,576 | 65,536 | 40 | 10,000,000 |
| `gemma-4-26b-a4b` | 256,144 | 65,536 | 20 | 10,000,000 |
| `glm-5.2` | 1,048,576 | 65,536 | 20 | 10,000,000 |
| `glm-5.3` | 1,048,576 | 65,536 | 20 | 10,000,000 |
| `glm-5.3-flash` | 1,048,576 | 65,536 | 40 | 10,000,000 |
| `grok-4.7` | 500,000 | 65,536 | 20 | 10,000,000 |
| `mimo-v2.6-flash` | 200,000 | 65,536 | 20 | 10,000,000 |
| `minimax-m3.1-flash` | 262,144 | 65,536 | 20 | 10,000,000 |
| `mistral-small-3.1-24b` | 128,000 | 65,536 | 20 | 10,000,000 |
| `qwen-3.8-27b` | 256,144 | 65,536 | 20 | 10,000,000 |
| `qwen-3.8-27b-uncensored` | 1,048,576 | 65,536 | 20 | 10,000,000 |
| `qwen-4-35b-a3b` | 1,048,576 | 65,536 | 20 | 10,000,000 |
| `stepfun-5` | 1,048,576 | 65,536 | 20 | 10,000,000 |
| `stepfun-5-uncensored` | 1,048,576 | 65,536 | 20 | 10,000,000 |

Every one of the above answered through the proxy on 2026-12-04 (`grok-4.7` and
`qwen-4-35b-a3b` joined the list that day, both also accepting an image part).
`grok-4.7` streams its thinking as `reasoning_content`, not `reasoning`, so its
config entry sets that field. `qwen-4-35b-a3b` has no published catalog rate
(models.dev only lists `qwen4-max`, a different model), so it is priced at `0`
rather than guessed — override it with `FASFAS_PROXY_PRICING` if you care about
the number.

Six more chat models are listed by the gateway but do not answer right now, so
they stay out of the config: `claude-opus-5-5` (429, the gateway gives it a
`0 / 0` quota and it times out), `glm-5.3-flash-uncensored` and
`llama-4-17b-16e` (502), `hy4-flash` (503), `muse-spark-1.2` and
`muse-spark-1.3` (400 `Model is unavailable`).

Non-chat endpoints, also metered on the gateway. The proxy paces them with their
own request and token caps:

| Model | Endpoint | Req/min | Tok/min |
| --- | --- | --- | --- |
| `dots-ocr` | `POST /v1/ocr` | 30 | 2,000,000 |
| `plamo-2-translate` | `POST /v1/translate` | 60 | 2,000,000 |
| `flux-1-dev` | `POST /v1/images/generations` | 5 | 100,000 |
| `qwen-image-2512` | `POST /v1/images/generations` | 5 | 100,000 |
| `qwen3-embedding-8b` | `POST /v1/embeddings` | 120 | 2,000,000 |
| `qwen3-reranker-8b` | `POST /v1/rerank` | 120 | 1,000,000 |
| `qwen3-tts-1.7b` | `POST /v1/audio/speech` | 20 | 2,000,000 |
| `voxtral-small-24b` | `POST /v1/audio/transcriptions` | 20 | 2,000,000 |

Probed 2026-12-04: `flux-1-dev` (image generation), `qwen3-embedding-8b`,
`qwen3-reranker-8b`, `dots-ocr` and `qwen3-tts-1.7b` answered `200`;
`qwen-image-2512` returned 502 and `plamo-2-translate` returned 404
`model not available`. Image, audio and OCR bodies are not chat payloads, so
the captions and compaction logic skip them, but they are still paced per model.

> The limits are **per key**: the gateway's real caps, as shown on each key's
> dashboard. The account total is the per-key cap × the number of configured
> keys, so two keys double what `/status` and the panel report. One key shows the
> original numbers.

- **Speed ranking (2026-12-02, end-to-end, 12k-token prompt, >256k-context models
  only):** glm-5.3-flash 48.4 tok/s, glm-5.3 45.1, stepfun-5 44.6,
  qwen-3.8-27b-uncensored 44.1, glm-5.2 41.0, stepfun-5-uncensored 40.2,
  deepseek-v4.1-flash-uncensored 36.3, deepseek-v4.1-flash-1 27.8,
  gemini-3.5-flash-lite 17.3. Wall clock from send to last byte, so reasoning
  tokens count. `minimax-m3.1-flash` was left out (context 262k is under the bar).
- `claude-opus-5-5` is off: the gateway gives it a `0 / 0` request and token
  limit and every call returns `429 token limit reached (0 of 0)`, so it is not
  in the config.
- **Verified against the live gateway (2026-12-02).** The ten models above answered
  with a real reply to "state the model you are, pong" through the proxy. Eleven
  more are listed by the gateway but answered `503`/`502`/`400 Model is
  unavailable` on both keys, streamed and not, repeatedly over three minutes:
  `claude-opus-5-5` (429, gateway-side `0 of 0` token limit), `deepseek-v4.1-flash-2`,
  `hy4-flash`, `mimo-v2.6-flash`, `muse-spark-1.2`, `muse-spark-1.3`,
  `mistral-small-3.1-24b`, `llama-3.3-70b`, `llama-4-17b-16e`, `gemma-4-26b-a4b`,
  `qwen-3.8-27b`. They stay out of the config until the gateway serves them.
- **The limits are per model, not shared.** The aggregate ceiling is 180 req/min
  and 104.9M tok/min per key, reached only by running every model at once;
  saturating one model leaves the others untouched.
- All ten are configured with tools, streaming and the context size the gateway
  reports (`minimax-m3.1-flash` is the exception at 262,144). Image input is not
  verified for them, so the example config declares text input; `glm-5.2` is
  listed in `FASFAS_PROXY_VISION_TARGETS` and gets its images captioned by
  `glm-5.3-flash` first.
- `glm-5.2` sees images through the proxy: OpenCode sends the image parts (the
  config declares `input: ["text", "image"]`), and the proxy replaces each one
  with a caption from the vision model before the request goes upstream
  (`FASFAS_PROXY_VISION_TARGETS=glm-5.2`). Without that, an image request gets
  `404 No endpoints found that support image input` from the gateway. Its real context is 1,048,576
  tokens: a 947,986-token prompt was accepted, and 1,048,577 was rejected with
  that maximum. `/v1/models` under-reports it as 200,000, so the config uses the
  measured value.
- `glm-5.3-flash` has the largest request budget (40 requests/minute per key).
  Its real context is 1,048,576 tokens: 1,037,508 accepted, 1,048,577 rejected
  with that maximum. `/v1/models` under-reports it as 200,000, so the config uses
  the measured value. All five reasoning efforts (`low`, `medium`, `high`,
  `xhigh`, `max`) returned 200 against the gateway. The rest of the list are
  20/minute per key, with the same 10,485,760-token minute cap.

> **Costs** in `/usage` and the panel are estimates using OpenCode's published
> token rates. They are not what this gateway bills (it currently bills nothing).

Everything in the table is overridable by the env vars below.

### Deprecated models

Models the gateway no longer serves. They are not offered, limited or listed in
the panel, and they are not in `opencode.fasfas.json`. Each one's last known
settings are here, so bringing it back is a copy-paste (`git log` also has the old
config entry).

| Model | Context | Output | Image | Req/min | Tok/min | Status | Retired | Why |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `qwen3.8-27b` | 1,000,000 | 65,536 | ✅ native | 20 | 3,000,000 | removed | 2026-11-16 | gone from `/v1/models`; calls return `404` |
| `sonnet-5.5` | 1,000,000 | 65,536 | ? native | 6 | 1,000,000 | removed | 2026-11-17 | gone from `/v1/models`; calls return `404` |
| `opus-5.5` (Claude Opus 5.5) | not recorded | not recorded | ? native | 100 | 5,000,000 | archived | 2026-11-19 | not on the gateway list; limits from the dashboard |
| `haiku-5.5` | 1,000,000 | 65,536 | ✅ native | 30 | 1,000,000 | removed | 2026-11-29 | gone from `/v1/models` |
| `mai-image-2.7-flash` | 4,096 | 4,096 | image out | none | none | removed | 2026-11-29 | image generation; gone from `/v1/models` |
| `mai-image-2.7` | 4,096 | 4,096 | image out | none | none | removed | 2026-11-29 | image generation; gone from `/v1/models` |
| `gemini-4-hydrogen` | 1,048,576 | 65,536 | ? native | 40 | 10,000,000 | removed | 2026-12-04 | gone from `/v1/models` |
| `kimi-k3` | 1,048,576 | 65,536 | ✅ native | 20 | 10,000,000 | removed | 2026-12-04 | gone from `/v1/models`; calls return `404` |
| `llama-3.3-70b` | 128,000 | 65,536 | ? native | 20 | 10,000,000 | removed | 2026-12-04 | gone from `/v1/models` |
| `inkling-2-small` | 128,000 | 65,536 | ? native | 20 | 10,000,000 | removed | 2026-12-04 | gone from `/v1/models`; calls return `404` |

- Retired models are not in either config and are not offered or limited. Their
  old config entries are in `git log` if one returns.
- Requests a retired model already served stay in the usage history with their
  cost (the proxy keeps their price internally), but the panel shows no row for it.
- To restore one: add its limits to `FASFAS_PROXY_LIMITS` / `FASFAS_PROXY_TOKEN_LIMITS`
  and its rates to `PRICING_DEFAULT` in `index.js`, then re-add the model to the
  provider config.

### How the limits were measured

Burst probes against the live gateway, one request at a time, 90s idle before
each model so no window carried leftover traffic:

| Model | `200`s before the first `429` | Message |
| --- | --- | --- |
| `glm-5.3-flash` | 20 | `(20 requests per minute)` |
| `haiku-5.5` | 20 | `(20 requests per minute)` |
| `deepseek-v4.1-flash` | 35+ (no failure) | dashboard shows 40/min |

Supporting observations: `retry-after` was accurate to the second (waited 50s →
`200`), 8 parallel `sonnet-5.5` calls produced 5 × `200` + 3 × `429` (the window
is shared, not per connection), saturating one model never throttled another,
`GET /models` does not consume the chat budget, and 3 back-to-back ~150k-token
prompts did not trip a token limit on their own.

## Install

### As an OpenCode plugin

Copy the plugin into the global plugin directory:

```sh
cp -r fasfas-proxy ~/.config/opencode/plugins/fasfas-proxy
```

One plugin dir carries both parts: `index.js` (the proxy) and
`gui-experimental.cjs` (the desktop panel) sit side by side, so a single
directory covers server and panel — the same merged layout prism adopted when it
dropped its split `prism-proxy` + `desktop-usage-panel` setup.

OpenCode discovers plugins there on start — no config entry required. Then point
the provider at the proxy. A complete provider block with all the models,
limits, capabilities and variants is in
[`opencode.fasfas.json`](./opencode.fasfas.json), which contains **no keys**:

```jsonc
{
  "providers": {
    "fasfas": {
      "package": "@opencode-ai/ai/providers/openai-compatible",
      "settings": {
        "baseURL": "http://127.0.0.1:17331/v1",
        "apiKey": "{env:FASFAS_API_KEY}",
        "timeout": 1800000,
        "headerTimeout": 600000,
        "chunkTimeout": 600000
      }
    }
  }
}
```

The key lives in the environment of the OpenCode server process, which forwards
it to the proxy, which forwards it upstream:

```powershell
[Environment]::SetEnvironmentVariable("FASFAS_API_KEY", "<key>", "User")   # PowerShell
```

```sh
export FASFAS_API_KEY="<key>"                                              # bash / zsh
```

### As a standalone daemon

The same file runs outside OpenCode, which is handy for testing against the
gateway directly:

```sh
node index.js        # or: bun index.js
```

## How pacing works

Each model gets its own limiter with two sliding windows — requests and tokens.
A request that would exceed either window waits for the next free slot; nothing
is dropped or rejected.

- **Estimates, then reconciles.** Token use is estimated from the prompt size
  (`chars / 4`, with inline data URLs collapsed so a screenshot is not counted as
  text) and reconciled against real usage once the response completes.
- **Upstream `429` is still handled.** If a limit changed, or another client
  shares the key, `retry-after` is honoured (capped at 120s), the limit in the
  message is learned and applied, and the request is re-dispatched — up to 6
  retries inside a 10-minute budget, after which the real `429` reaches the client.
- **A prompt larger than the whole budget is still admitted.** It is clamped to
  the budget and queued behind existing traffic instead of waiting forever.
- **Transient `5xx` is retried** (`502`, `503`, `504`, `520`, `522`, `524`) with
  the same body and a 0.5/1/2/4/8s backoff (capped at 15s), up to 5 attempts,
  inside the normal rate-limit budget, then the real error is forwarded. The log
  line carries the body size, so a deterministic oversized-body failure is easy
  to tell apart from a genuine outage.
- **A `400001` MaaS rejection is retried too.** `[400001] The request is
  invalid: the request was rejected by an internal MaaS component` is a gateway
  fault on a perfectly good body, so it is absorbed like a `5xx` — with a
  shorter 0.25→4s backoff inside a 60s budget, because a live turn is waiting on
  it. The same detection covers an error frame that arrives after a `200` status.
  A provider explicitly refusing the body (`upstream_rejected_request`) is still
  forwarded, since replaying it cannot help.
- **A stream that ends without `finish_reason` is closed properly.** Some
  upstreams drop the last frame; the proxy then writes a
  `finish_reason: "stop"` frame and `[DONE]` itself, so the client accepts the
  turn instead of failing with *stream ended without finish_reason*.
- **Retries are visible.** `/status` reports `retries5xx` plus a per-session map
  keyed by `x-opencode-session-id`, which the desktop plugin renders as a
  composer pill (`Working (12s · retrying 2 · HTTP 502)`).

## Overflow spill

A saturated model makes every extra request wait for a slot. With a rule, a
request that would wait longer than a threshold is sent to a fallback model
instead of queueing — the same idea as the compaction handoff, applied to
ordinary traffic.

```
FASFAS_PROXY_OVERFLOW="glm-5.3-flash=deepseek-v4.1-flash-1017:20s"
```

- Off by default: it swaps the model mid-conversation, so it is opt-in.
- The rule also applies to upstream `429`s: if the required wait exceeds the
  threshold, the request spills immediately instead of sleeping.
- A spilled response carries `x-fasfas-overflow: glm-5.3-flash->deepseek-v4.1-flash-1017`, and the
  log line is `overflow sonnet-5.5 -> haiku-5.5 (…)`.
- `/status` reports the rules and a spill count per source model.
- A request never spills twice, so a fallback cannot chain.

## Images

Every model on this gateway accepts images natively, so images are forwarded
untouched — no captioning, no loss of pixels. That matters for anything that has
to *see* the picture rather than hear about it.

If an upstream does reject an image request with `400`, the proxy retries that
request **once** with the images captioned by `glm-5.3-flash`, so a text-only
endpoint — or a corrupt image — still gets a usable answer instead of a failed
turn. Captions are cached by image hash (1h TTL, 200 entries).

```
upstream rejected an image request for sonnet-5.5 (400); retrying with captions :: …
```

> A `400` here is usually about the image bytes, not vision support: the
> Anthropic-backed models validate the PNG and reject one whose chunk CRC is
> wrong, while the GLM/Qwen/DeepSeek endpoints accept it silently.

Forcing captioning for a model that is genuinely blind is on by default for
`glm-5.2` (text-only). To add another:

```sh
FASFAS_PROXY_VISION_TARGETS="glm-5.2,other-text-only-model"
```
FASFAS_PROXY_VISION_TARGETS="some-text-only-model"
```

Accepted image shapes for that path: `image_url`, `image` with `source.data`, and
`input_image`. If the vision call fails, the image becomes
`[Image attached by the user — vision analysis unavailable]` and the turn proceeds.

## Compaction protection

Compaction sends the whole session as one large, tool-less request. When the
provider ends that stream with a `content-filter` finish reason, OpenCode aborts
with *"Compaction summary was blocked by the provider"* — a safety decision, not a
quota problem.

A request counts as compaction when it carries **no tools** and its messages
exceed `FASFAS_PROXY_COMPACTION_MIN_BYTES` characters. Such a request:

1. **waits for a quiet window** — it will not start while another request is in
   flight, so it never competes for the per-minute budget (120s ceiling);
2. **is buffered**, because the finish reason only arrives at the end and the
   decision depends on it;
3. **fails over** to `FASFAS_PROXY_COMPACTION_MODEL` (`glm-5.3-flash`) on a
   content-filter finish, an error finish, or any `4xx` — a different upstream
   applies a different classifier, so the same body usually summarizes fine.

```
compaction blocked model=haiku-5.5 status=200 finish=content_filter; handing off to glm-5.3-flash
compaction handoff model=glm-5.3-flash status=200 finish=stop bytes=4821
```

Normal tool-carrying requests are never buffered or rerouted, so streaming latency
is unchanged outside compaction.

## Keys

> **One key per user.** Every user should have exactly one key. Using more than
> one is at your own risk: the gateway may treat extra keys as a way around its
> limits, and any consequence of that is yours, not this project's. Multi-key
> support exists because the proxy can handle it, not because it is endorsed.

The gateway meters each key on its own, so a second key is a second set of
per-model windows. Keys are added in the panel's **Keys** section and stored in
`keys.json` next to the plugin (never in the repo, never in `opencode.json`,
which holds only a placeholder credential).

- **One session is one key.** A session is pinned to a key the first time it is
  seen, and every request it makes is charged to that key's windows and no other.
  There is no round-robin and no borrowing: a session on key 1 never spends
  key 2's budget.
- **New sessions take the key with fewer live sessions.** "Live" means seen in the
  last 30 minutes; sessions that ended hours ago do not count as load. Pins are
  forgotten after 14 days.
- **Pins follow their key.** Removing key 1 shifts key 2 down, and its sessions go
  with it. Sessions that were on the removed key are placed again on their next
  request.
- **Totals scale with keys.** `/status` and the panel report the per-key cap times
  the number of keys, so one key shows the original numbers and two show double.
- The panel lists live sessions as a table: session, key, model, **Req** (requests
  this session sent in the last minute out of its key's per-minute cap, e.g. `3/6`),
  **TPM** (its tokens in the last minute as a share of the key's token cap) and
  state. The tooltips add the whole key's use. Both are rolling-minute counts
  recomputed on every poll, so they empty on their own as requests age out. A
  session whose request overflowed shows the model that served it with a `*` (the
  tooltip names the model it was meant for), and the main table marks a model with
  `*N` (N = requests that overflowed onto it in the last minute) while it is
  serving overflow from another. Each key row has **Show**, **Edit**, **Pin** (glue the open session to it) and
  **×**.

The provider's `apiKey` in OpenCode only has to be non-empty once keys are in the panel's Keys section: the proxy replaces the inbound credential with the pooled key for the session. The example uses `{env:FASFAS_API_KEY}`; any placeholder works.

## Configuration

| Env var | Default | Meaning |
| --- | --- | --- |
| `FASFAS_PROXY_PORT` | `17331` | listen port (`127.0.0.1` only) |
| `FASFAS_PROXY_UPSTREAM` | `https://ai.coffeevps.com/v1` | upstream base URL |
| `FASFAS_PROXY_LIMITS` | table above | requests: `model=max/window`, `*=fallback`, `0` = unlimited |
| `FASFAS_PROXY_TOKEN_LIMITS` | table above | tokens: `model=tokens/window` |
| `FASFAS_PROXY_PRICING` | table above | `model=in/out/cached`, USD per 1M tokens |
| `FASFAS_PROXY_RL_BUDGET_MS` | `600000` | wall-clock ceiling for `429` waits per request |
| `FASFAS_PROXY_VISION` | on | `0` disables the caption fallback |
| `FASFAS_PROXY_VISION_TARGETS` | `glm-5.2` | models to caption for unconditionally (`*`, `prefix*` allowed); `glm-5.2` is text-only |
| `FASFAS_PROXY_VISION_MODEL` | `glm-5.3-flash` | captioning model |
| `FASFAS_PROXY_VISION_PROMPT` | built-in | caption prompt override |
| `FASFAS_PROXY_OVERFLOW` | (none) | `from=to:wait` spill rules, e.g. `glm-5.3-flash=deepseek-v4.1-flash-1017:20s` |
| `FASFAS_PROXY_DOWN_FALLBACK` | `glm-5.3-flash` | what a request goes to once the prober has marked its model down, with no per-model rule needed; also the target of a `5xx` that outlives every retry. Set in the deployed `~/.config/opencode/service.json`, which only takes effect on a service restart |
| `FASFAS_PROXY_DOWN_PROBE_MS` | `300000` | how often offered models are re-probed, both to notice a dead one and to lift it again |
| `FASFAS_PROXY_DOWN_PROBE_MODELS` | every model with a context window | restrict probing to these models; `none` turns the prober off entirely |
| `FASFAS_PROXY_COMPACTION` | on | `0` disables compaction protection |
| `FASFAS_PROXY_COMPACTION_MODEL` | `glm-5.3-flash` | fallback for blocked summaries |
| `FASFAS_PROXY_COMPACTION_MIN_BYTES` | `20000` | prompt size that marks a tool-less request as compaction |
| `FASFAS_PROXY_IMAGE_SHRINK_MB` | `8` | body size (MB) where the oldest images are replaced by a note, until the body is 90% of this size |
| `FASFAS_PROXY_MAX_IMAGES` | `6` | max image parts kept in a request; older ones become `(Image previously shared)` |
| `FASFAS_PROXY_PING_TIMEOUT_MS` | `30000` | hard limit for one ping, including any wait for a limiter slot |
| `FASFAS_PROXY_PING_WAIT_MS` | `180000` | slot wait for a ping; capped by the ping timeout above |

Window units are `ms`, `s`, `m`, `h`. A plugin code change needs a service
restart: a config reload deliberately reuses the running instance instead of
closing it, so a reload cannot kill streams that are mid-turn.

## Endpoints

- `GET /healthz` → `fasfas-proxy OK`
- `POST /admin/reload` (header `x-fasfas-admin: 1`) → swaps in the current
  `index.js` without restarting the OpenCode service. The new file is loaded
  first, so a broken edit leaves the running proxy untouched. Requests already in
  flight finish on the old code. Keys, pins and usage history carry over; the
  in-memory rate windows start empty.
- `GET /keys` → masked keys, live session counts per key, the pins, and every
  session seen in the last 30 minutes with its key, state and last model.
  `POST /keys` takes `{"add":…}`, `{"set":n,"key":…}`, `{"remove":n}` or
  `{"pin":{"session":…,"key":n}}`. `GET /keys/reveal?slot=n` returns one full key
  to a local client only, and refuses browser origins.
- `GET /status` → limits, vision config, compaction config, per-model counters
  (`total`, `throttled`, `retries`, `tokensUsed`), CORS enabled, `no-store`
- `GET /usage` → per-model totals for `24u` (since 00:00 UTC), `24h`, `7d`, `30d`, `all`:

```json
{
  "pricing": { "sonnet-5.5": { "in": 2, "out": 10, "cached": 0.1 } },
  "windows": { "24h": { "requests": 643, "input": 9274153, "output": 69089, "cost": 10.1 } },
  "models": {
    "24h": {
      "sonnet-5.5": { "requests": 111, "input": 4578856, "output": 31554, "reasoning": 0,
                      "cached": 0, "cachedPct": 0.4, "inputReal": 147328380,
                      "avgTps": 0, "meanTps": 0, "medTps": 0, "lastTps": 0, "tpsN": 0,
                      "ttftMs": 0, "ttftN": 0, "avgMs": 0, "cost": 9.473252, "seeded": 1 }
    }
  },
  "lifetime": { "sonnet-5.5": { "requests": 111, "input": 4578856, "output": 31554 } }
}
```

Costs bill cached tokens at the cached-read rate instead of the input rate.
Records live in `.fasfas-usage.jsonl` (30-day retention) and lifetime totals in
`.fasfas-usage.json`.

**How the speed numbers are measured**

- **tok/s** is decode speed. The clock starts at the first streamed frame that
  carries model text (not the first byte), and stops at the last one. Output
  tokens after the first are divided by that window. The panel's average is
  token-weighted: all measured tokens over all measured time. The tooltip also
  shows the mean and median of the per-request rates, and the latest one.
  Replies under 16 tokens, replies that arrive in one frame, and non-streamed
  replies are left out, because their timing is noise.
- **TTFT** is time to first token: request sent to the first text frame.
- **cached %** is cached ÷ input, from requests the proxy carried. Imported
  history has no cache data and is left out. Claude models (haiku, sonnet) only
  cache when requests carry `cache_control`, which the example config enables with
  `compatibility.cacheFormat: "anthropic"`. DeepSeek and GLM cache automatically.

### Seeding history

The proxy only knows about requests it carried. Backfill from the provider
dashboard so the panel is not empty on day one:

```sh
node scripts/seed-usage.mjs --dir ~/.config/opencode/plugins/fasfas-proxy \
  --data scripts/billing-2026-11-15.json --hours 2
```

`scripts/billing-2026-11-15.json` holds the snapshot that was imported (641
requests, 9,341,717 tokens). Seeded rows count their full request and token
totals but are excluded from the TPS and latency averages, which only real
observations can describe; re-running replaces the previous seeds.

## Desktop sidebar panel

`gui-experimental.cjs` (in the same plugin dir as `index.js`) adds a **Fasfas
usage** tab to the session side region:

- summary cards for requests, input, output and cost;
- one row per model — requests, in, out, reasoning, cached, tok/s, latency, cost;
- a totals row with the same padding as the model rows;
- a `24u | 24h | 7d | 30d | all` switch (default `24u`, since 00:00 UTC), a **↻** refresh button and 5s auto-refresh;
- a composer pill while the routed session is working:
  `Working (12s · retrying 2 · HTTP 502)`, the retry part appearing only when the
  proxy is re-sending a request. This replaces a standalone working-timer plugin —
  install one or the other, never both, or you get two pills;
- opens from the side region's **+** menu or the command palette.

Two reliability notes, adopted from prism's split-layout fix series: the panel
keeps polling while a tab is hidden (it used to permanently freeze after 15s
away), and the last fetched usage/keys/sessions are cached at module scope, so
switching sessions renders the last known data immediately instead of sitting
empty for a refresh interval.

It is an experimental GUI plugin (`gui-experimental.cjs`), prebuilt as CommonJS
with no build step, so it is copied rather than compiled. The desktop reads the
bundle when a window starts — restart the window after copying. Options when the
plugin is listed in `opencode.jsonc`: `refreshMs` (min 1000) and `usageEndpoint`.

## Verified against the live gateway

```
8 requests to sonnet-5.5 (6/min cap)  -> 8 x 200 in 62s, zero 429s (one waited 54.4s)
64x64 four-quadrant image             -> haiku and sonnet named all four colours natively
image request rejected with 400       -> retried once with captions, turn succeeded
compaction blocked by content-filter  -> retried on glm-5.3-flash
657k-token prompt                     -> needle found at 90% depth in 10s
>1,048,576 tokens                     -> 400 with a clear "maximum context length" message
```

## Tests

```sh
node test/run-tests.mjs                        # offline, mock upstream, fast
FASFAS_API_KEY=... node test/live-check.mjs    # real gateway, real quota
```

64 offline assertions cover passthrough and streaming, `/v1` path handling,
request pacing past a 2-per-second window, token budgets, per-model window
isolation, `429` absorption, images forwarded untouched, caption fallback after a
`400`, overflow spill on both queue wait and upstream `429`, compaction
detection/defer/fallback, and `/usage` accounting with pricing.

## Operational notes

- Listen address is fixed to `127.0.0.1`; if the port is busy the plugin retries
  every 5s, so a standalone instance can hand over to the plugin without manual
  steps.
- Logs go to the OpenCode server log plus `.fasfas-proxy.log`, truncated at 2 MB.
  Every request is logged with model, stream flag, bytes, status, finish reason
  and duration; non-2xx bodies are logged in full.
- Request bodies are buffered so retries can replay them and compaction can
  inspect the finish reason before forwarding.
- Process-level crash guards keep a plugin rejection from taking down the server.
- One plugin dir (`plugins/fasfas-proxy/`) holds `index.js` and the GUI bundle;
  the state files (`keys.json`, `.fasfas-usage.json(l)`, log) live next to them,
  so moving to the merged layout keeps the key pool and usage history where they
  were. The obsolete `plugins/fasfas-usage/` dir is removed by
  `scripts\deploy.ps1`; the desktop picks the bundle up on its next start.

## Not implemented yet

Done and covered by tests: transparent retry for `5xx`/`429`/MaaS `400001`,
in-band error frames, and finish-reason injection on a truncated stream.

Only add these if the gateway misbehaves further: SSE chunk schema validation,
mid-stream continuation after a dropped connection, buffer-until-complete mode,
tool-call text repair, and keepalive comments while a request is queued.

## License

MIT
