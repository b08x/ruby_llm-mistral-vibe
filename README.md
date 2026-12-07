# ruby_llm-mistral_vibe

Local `RubyLLM` provider backed by the Mistral Vibe CLI (`vibe -p` / `--prompt-file`) in headless mode.

## Installation

Add to your Gemfile:

```ruby
gem "ruby_llm-mistral_vibe"
```

Or install directly:

```bash
gem install ruby_llm-mistral_vibe
```

Requires `vibe` CLI `>= 3.0.0` installed and authenticated (`vibe --setup`).

## Usage

Requiring `ruby_llm-mistral_vibe` registers `:mistral_vibe` automatically:

```ruby
require "ruby_llm-mistral_vibe"

chat = RubyLLM.chat(model: "glm-5-3", provider: :mistral_vibe)
response = chat.ask("Reply with exactly: pong")
puts response.content
puts response.tokens.to_h
```

### Model Aliases

`--model` passes a configured model alias from `~/.vibe/config.toml` (not an arbitrary upstream model ID). If the RubyLLM model ID is empty, the provider falls back to `ENV["VIBE_MODEL"]`, and otherwise lets `vibe` use `active_model` from `~/.vibe/config.toml`. Unknown aliases exit with status `1` (`usage/config error`).

### Streaming

Passing a block runs `vibe --output streaming` and yields a `RubyLLM::Chunk` per completed assistant history entry:

```ruby
chat.ask("Summarize this") do |chunk|
  print chunk.content
end
```

Note: `vibe --output streaming` emits completed history entries (NDJSON), not token-by-token deltas. Streaming granularity is per-completed-entry.

### Structured Output (`with_schema`)

`vibe` does not natively enforce JSON schemas via a CLI flag. When `schema:` is given, `ruby_llm-mistral_vibe`:

1. Embeds the JSON schema and a JSON-only instruction in the prompt.
2. Strips markdown code fences from the assistant reply.
3. Parses with `JSON.parse` and validates gem-side with `json_schemer`.
4. Raises `RubyLLM::Providers::MistralVibe::Error` naming the parse or validation failure if the output does not conform.

```ruby
schema = {
  type: "object",
  required: ["count"],
  properties: {count: {type: "integer"}},
  additionalProperties: false
}

response = chat.with_schema(schema).ask("Count to 3")
response.parsed # => {"count" => 3}
```

### Connector & MCP Tool Filtering

Filter Vibe's built-in, connector, and MCP tools per request using repeatable `--enabled-tools` and `--disabled-tools` patterns (exact names, globs like `bash*`, or `re:` regular expressions):

```ruby
response = chat.with_provider_options(
  mistral_vibe: {
    enabled_tools: ["bash*", "re:^connector_"],
    disabled_tools: ["bash_rm"]
  }
).ask("Search GitHub issues")

response.raw[:effects] # => [{id: "...", toolName: "connector_github_...", ...}]
response.tool_calls    # => {} (empty RubyLLM::ToolCall::Collection; RubyLLM never executes Vibe connector tools locally)
```

### Configuration & `vibe_home` Isolation

Global options can be configured via `RubyLLM.configure`:

```ruby
RubyLLM.configure do |config|
  config.mistral_vibe_cli_path = "/usr/local/bin/vibe" # or ENV["VIBE_BIN"]
  config.mistral_vibe_working_directory = nil          # default: fresh Dir.mktmpdir per request
  config.mistral_vibe_timeout = 300                    # seconds
  config.mistral_vibe_max_turns = 10
  config.mistral_vibe_max_tokens = 16_000
  config.mistral_vibe_max_price = 1.0
  config.mistral_vibe_time_limit = 120
  config.mistral_vibe_vibe_home = nil                  # default: unset (uses ~/.vibe)
end
```

**Trust boundary**:
- By default, each request runs in a fresh `Dir.mktmpdir` working directory to avoid repo-local `AGENTS.md` and session leakage, while leaving `VIBE_HOME` unset so your `~/.vibe` connectors, MCP servers, and auth remain available.
- Setting `vibe_home` (or `mistral_vibe_vibe_home`) passes `VIBE_HOME` to the child process. Because `vibe` stores authentication alongside config in `VIBE_HOME`, an alternate `vibe_home` directory must be initialized with `vibe --setup` or have credentials copied into it.

## Supported & Unsupported Features

| Feature | Status | Notes |
|---|---|---|
| Text completion | Supported | `vibe --prompt-file --output json` |
| System instructions | Supported | Delivered via `--system-prompt-file` |
| Streaming | Supported | `vibe --output streaming` (per-completed-entry chunks) |
| Structured output (`with_schema`) | Supported | Prompt-embedded + `json_schemer` validation |
| Connector/MCP tool filtering | Supported | `enabled_tools` / `disabled_tools` in `provider_options` |
| `RubyLLM::Tool` | Unsupported | Raises `UnsupportedFeatureError` |
| `temperature` | Unsupported | Raises `UnsupportedFeatureError` |
| `with_thinking` | Unsupported | Raises `UnsupportedFeatureError` (`vibe` 3.0.4 lacks `--thinking`) |
| Per-request HTTP `headers` | Unsupported | Raises `UnsupportedFeatureError` |
| `attachments` / `:tool` messages | Unsupported | Raises `UnsupportedFeatureError` |

## Development

```bash
bundle exec rspec            # Non-live specs (fixture fakes)
bundle exec rspec --tag live # Live smoke specs against installed `vibe` (spends API credits)
bundle exec rubocop
./bin/pry                    # Interactive Pry console with `:mistral_vibe` registered
```

Runnable examples live in `examples/` and work both standalone (`bundle exec ruby -Ilib examples/01_basic_chat.rb`) and inside `./bin/pry` (`load "examples/01_basic_chat.rb"`), using `ENV.fetch("VIBE_MODEL", "mistral-small")` against the local `vibe` CLI.
