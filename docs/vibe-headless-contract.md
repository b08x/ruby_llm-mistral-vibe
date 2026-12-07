# Vibe 3.0.4 Headless CLI Contract

Verified against `vibe 3.0.4` (`/home/b08x/.local/bin/vibe`) on 2026-12-07 via live probes:
- `vibe -p "Reply with exactly: pong" --output json --output-dir ...`
- `vibe -p "Reply with exactly: pong" --output streaming --output-dir ...`

## Observed `--output json` Schema

Stdout is a single JSON array of history entries (`spec/fixtures/vibe_json_pong.json`).

Common fields on every entry:
- `id` (String)
- `sessionId` (UUID String)
- `turnId` (String)
- `inputEntryId` (String or `null`)
- `createdAt`, `updatedAt` (Integer epoch ms)
- `generationStatus` (String, e.g. `"completed"`)
- `relatedEntryId` (String or `null`)
- `type` (String: `"message"`, `"reasoning"`, `"effect"`, `"checkpoint"`, `"notice"`, `"agent_result"`)

### `type: "message"`
- `role`: `"user"` or `"assistant"`
- `content`: Array of content block objects, e.g. `[{"type": "text", "text": "pong"}]` (text lives in each block's `"text"` field, not top-level)
- `source`: `"turn_start"` (user) or `"harness"` (assistant)
- `userDisplayContent`: `null` or String
- `outcome`: `null` (user) or `{"type": "committed"}` / `{"type": "discarded", "cause": "..."}` (assistant)

### `type: "reasoning"`
- `text`: String (model reasoning trace)
- `summary`: Array
- `outcome`: `{"type": "committed"}` or `{"type": "discarded", ...}`

### `type: "effect"`
- Represents a connector/MCP/builtin tool execution:
  - `id`: String
  - `detail`: Hash (`{"toolName": "...", "input": {...}}`) or top-level `toolName` / `input` depending on entry shape
  - `state`: Hash (`{"status": "...", "output": ..., "error": ...}`)

## Observed `--output streaming` Schema

Stdout is NDJSON (`spec/fixtures/vibe_streaming_pong.ndjson`), emitting one JSON object per line as each history entry reaches `generationStatus: "completed"`.
Streaming granularity is per-completed-entry, not token-by-token deltas.

## Observed `--output-dir <DIR>` (`export.json`) Schema

Written on every exit (`spec/fixtures/vibe_export_pong.json`):
- `outcome`: `"finished"` (or error/limit outcome)
- `stop_reason`: `null` or String (populated on limit/refusal stops such as exit 3)
- `error`: `null` or String
- `session_id`: UUID String
- `usage`:
  - `input_tokens`: Integer
  - `output_tokens`: Integer
  - `cached_input_tokens`: Integer
  - `total_tokens`: Integer
- `cost_usd`: Float
- `steps`: Integer
- `config.active_model`: String (e.g. `"glm-5-3"`)
- `limits`: `{"max_turns": null, "max_price": null, "max_tokens": null, "time_limit_s": null}`
- `warnings`: Array of `{"message": "...", "source": "..."}`
- `schema_version`: `1`
- `vibe_version`: `"3.0.4"`
- `exit_code`: Integer

## Exit Codes

- `0`: Finished
- `1`: Usage / configuration error (e.g. unknown `--model` alias)
- `2`: Infrastructure failure
- `3`: Limit / refusal / deadline / terminated (`--time-limit`, `--max-turns`, `--max-tokens`, `--max-price`, SIGTERM)
- `4`: Aborted
