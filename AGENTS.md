# AGENTS.md - ruby_llm-mistral_vibe

## Project summary

`ruby_llm-mistral_vibe` is a Ruby gem (v0.1.0, Ruby >= 3.2) that registers a `:mistral_vibe` provider for RubyLLM (`>= 2.1.1`). It shells out to the headless Mistral Vibe CLI (`vibe`, >= 3.0.0, via `vibe --prompt-file --output json|streaming`) instead of making HTTP calls to an LLM API.

**Dependencies:** `ruby_llm`, `json_schemer` (>= 2.0, < 3.0). The `vibe` CLI must be installed and authenticated (`vibe --setup`) for live usage. Tests use a `spec/fixtures/fake_vibe` Ruby stub instead of the real CLI.

## Essential commands

```bash
bundle install                          # install gems (Ruby 4.0.4 per .ruby-version)
bundle exec rspec                       # non-live specs only (fixture fakes, no API credits)
bundle exec rspec --tag live            # live smoke specs against installed `vibe` (spends API credits)
bundle exec rubocop                     # lint (standardrb diagnostics via LSP)
bundle exec rake                        # default task = quality + spec (reek + rubocop + rspec)
bundle exec rake quality                # reek + rubocop only
bin/pry                                 # interactive Pry console with :mistral_vibe registered
bundle exec ruby -Ilib examples/01_basic_chat.rb   # run an example standalone
```

`bin/rspec`, `bin/rake`, `bin/console`, `bin/pry` exist as convenience wrappers. `bundle exec` prefixes are safest since the gemspec uses `rubygems_mfa_required`.

## Code organization

```
lib/ruby_llm-mistral_vibe.rb          # entrypoint: requires libs, registers :mistral_vibe provider
lib/ruby_llm/providers/mistral_vibe.rb # RubyLLM::Providers::MistralVibe (Provider subclass)
lib/ruby_llm/mistral_vibe/version.rb   # VERSION = "0.1.0"
lib/ruby_llm/mistral_vibe/command_builder.rb  # builds `vibe` argv, env, exit-code error messages
lib/ruby_llm/mistral_vibe/execution.rb        # drives prompt files, capture/streaming, response finalization
lib/ruby_llm/mistral_vibe/options.rb          # resolves/validates provider_options + config
lib/ruby_llm/mistral_vibe/parser.rb           # parses history JSON/NDJSON + export.json into RubyLLM objects
lib/ruby_llm/mistral_vibe/process_io.rb       # Open3 subprocess with IO.select wall-clock timeouts
lib/ruby_llm/mistral_vibe/request_builder.rb  # validates RubyLLM params, builds prompt text
lib/ruby_llm/mistral_vibe/runner.rb           # working dirs, CLI version check (>= 3.0.0), process execution
lib/ruby_llm/mistral_vibe/structured_output.rb # schema embedding, fence stripping, json_schemer validation
spec/                                       # RSpec suite; spec_helper + support/ + fixtures/fake_vibe
examples/                                   # 01..06 standalone examples (require `vibe` CLI + VIBE_MODEL)
docs/vibe-headless-contract.md              # observed vibe 3.0.4 CLI contract (schemas, exit codes)
```

## Control / data flow

1. `RubyLLM.chat(model:, provider: :mistral_vibe)` -> `Providers::MistralVibe#complete(messages, **params, &stream)`
2. `Options.resolve` merges `provider_options[:mistral_vibe]` over `RubyLLM.config` mistral_vibe_* settings; validates allowed keys (`enabled_tools`, `disabled_tools`, `max_turns`, `max_tokens`, `max_price`, `time_limit`, `working_directory`, `cli_path`, `vibe_home`, `timeout`). Top-level provider_options keys other than `mistral_vibe` raise `UnsupportedFeatureError`.
3. `RequestBuilder.build` validates unsupported RubyLLM params (tools, temperature, thinking, headers, citations, provider_tools, compaction, end_user, max_output_tokens, attachments, tool messages) then builds prompt text (single user message inline; multi-turn as JSON transcript in a "Continue the conversation..." wrapper) plus optional schema embedding.
4. `Runner#with_working_directory` uses a fresh `Dir.mktmpdir` per request unless `working_directory` is configured.
5. `Runner#ensure_cli_compatible!` runs `vibe --version` once per `[cli_path, vibe_home]` key, requires >= 3.0.0.
6. `Execution#run` writes prompt/system-prompt temp files, builds the `vibe` argv (`--prompt-file`, `--output json|streaming`, `--output-dir`, `--system-prompt-file`, `--model`, tool flags, limit flags), captures stdout/stderr via `ProcessIo` (Open3 + IO.select with timeout; process group TERM then KILL on timeout), reads `export.json` from output dir, parses history, filters discarded entries, builds a `RubyLLM::Message` with tokens/finish_reason from export.json.
7. Streaming: `--output streaming` NDJSON parsed line-by-line; yields `RubyLLM::Chunk` per committed assistant message entry (per-entry granularity, not token deltas).
8. Structured output: schema embedded in prompt, markdown fences stripped, `JSON.parse` + `json_schemer` validation; raises `RubyLLM::Providers::MistralVibe::Error` on failure.

Exit codes observed from `vibe 3.0.4`: 0 finished, 1 usage/config error, 2 infrastructure failure, 3 limit/refusal, 4 aborted.

## Naming conventions & style

- Every source file begins with `# frozen_string_literal: true`.
- Namespace: `RubyLLM::MistralVibe` (modules with `module_function`) and `RubyLLM::Providers::MistralVibe` (Provider subclass).
- Error classes: `Error < RubyLLM::Error`, `TimeoutError < Error`, `UnsupportedFeatureError < Error`.
- Configuration keys: `mistral_vibe_cli_path`, `mistral_vibe_working_directory`, `mistral_vibe_timeout`, `mistral_vibe_max_turns`, `mistral_vibe_max_tokens`, `mistral_vibe_max_price`, `mistral_vibe_time_limit`, `mistral_vibe_vibe_home`.
- Env overrides: `VIBE_BIN` (cli path default), `VIBE_MODEL` (model fallback when model id empty), `VIBE_HOME` (only set when `vibe_home` configured).
- `module_function` style for module-level utilities; `class Runner` for stateful coordination.
- 2-space indentation, no trailing whitespace, double quotes for strings unless interpolating.

## Testing approach

- RSpec 3.13, `spec_helper.rb` enables SimpleCov (unless `COVERAGE=no`), disables monkey patching, random order, warnings on, `config.color = true`.
- `spec/fixtures/fake_vibe` is a Ruby stub of the `vibe` CLI; specs drive it via env vars (`FAKE_VIBE_JSON_FILE`, `FAKE_VIBE_STREAM_FILE`, `FAKE_VIBE_EXPORT_FILE`, `FAKE_VIBE_EXIT_CODE`, `FAKE_VIBE_RECORD_FILE`, `FAKE_VIBE_SLEEP`).
- `spec/live_smoke_spec.rb` is tagged `:live` and excluded by default (`config.filter_run_excluding :live`); it hits the real `vibe` CLI and spends API credits. Model comes from `ENV["VIBE_MODEL"]` (default `mistral-small`).
- `around` blocks save/restore `RubyLLM.config` and `ENV` between specs to avoid leakage.
- `with_record_file` helper captures the fake CLI's invocation payload (argv, cwd, vibe_home, vibe_model, prompt, system_prompt).
- `spec/support/shared_contexts/temp_dir.rb` provides a `with temporary directory` shared context.

## Gotchas / non-obvious patterns

1. **No network in this provider.** It is `local?` and `assume_models_exist?`; `list_models` returns `[]`; `api_base` is `http://127.0.0.1`. All work happens via subprocess.
2. **Temp working directory per request by default.** `Dir.mktmpdir` prevents repo-local `AGENTS.md`/session leakage, but means relative paths in prompts resolve against a temp dir, not the project root.
3. **`VIBE_HOME` is unset by default.** Auth/connectors/MCP servers in `~/.vibe` stay available. Setting `mistral_vibe_vibe_home` passes `VIBE_HOME` to the child process; an alternate dir must be initialized with `vibe --setup` or have credentials copied in.
4. **Model resolution:** empty/nil RubyLLM model id falls back to `ENV["VIBE_MODEL"]`, then lets `vibe` use `active_model` from `~/.vibe/config.toml`. `--model` takes a configured alias, not an arbitrary upstream model ID; unknown aliases exit 1.
5. **Structured output is prompt-embedded, not native.** The schema is appended to the prompt and validated gem-side with `json_schemer`; `response.parsed` returns the raw validated text string.
6. **Streaming granularity:** `vibe --output streaming` emits completed history entries as NDJSON, not token-by-token deltas. Joined chunk content equals the non-streamed response content.
7. **RubyLLM features that raise `UnsupportedFeatureError`:** `RubyLLM::Tool` calls, `temperature`, `with_thinking`, per-request `headers`, `attachments`, `:tool` messages. Falsy/empty values (e.g. `citations: false`, `provider_tools: []`) are allowed.
8. **Timeouts:** wall-clock via `Process.clock_gettime(CLOCK_MONOTONIC)`; default 300s; on expiry the process group is TERM'd then KILL'd.
9. **Version check is cached** per `[cli_path, vibe_home]` pair in `@verified_versions`; `vibe --version` must emit `\d+\.\d+\.\d+` and be >= 3.0.0.
10. Errors: `Errno::ENOENT` (vibe not installed) maps to a friendly `Error`; non-zero exit maps via `CommandBuilder.format_exit_error` using `export.json` + stderr.

## Related docs

- `docs/vibe-headless-contract.md` - observed `vibe 3.0.4` headless CLI contract: stdout JSON/NDJSON schemas, `export.json` schema, exit codes.
- `README.md` - installation, usage, model aliases, streaming, structured output, tool filtering, configuration & `vibe_home` isolation, supported/unsupported feature table, development commands.
