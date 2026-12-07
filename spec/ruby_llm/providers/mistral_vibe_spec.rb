# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe RubyLLM::Providers::MistralVibe do
  let(:fake_vibe) { SPEC_ROOT.join("fixtures/fake_vibe").to_s }
  let(:json_pong_path) { SPEC_ROOT.join("fixtures/vibe_json_pong.json").to_s }
  let(:streaming_pong_path) { SPEC_ROOT.join("fixtures/vibe_streaming_pong.ndjson").to_s }
  let(:export_pong_path) { SPEC_ROOT.join("fixtures/vibe_export_pong.json").to_s }

  around do |example|
    saved_config = RubyLLM.config.dup
    saved_env = ENV.to_h
    configure_fake_vibe
    example.run
  ensure
    ENV.replace saved_env
    RubyLLM.instance_variable_set :@config, saved_config
  end

  def configure_fake_vibe
    RubyLLM.configure do |config|
      config.mistral_vibe_cli_path = fake_vibe
      %i[
        working_directory timeout max_turns max_tokens max_price time_limit vibe_home
      ].each { |key| config.public_send "mistral_vibe_#{key}=", nil }
    end
    ENV["FAKE_VIBE_JSON_FILE"] = json_pong_path
    ENV["FAKE_VIBE_STREAM_FILE"] = streaming_pong_path
    ENV["FAKE_VIBE_EXPORT_FILE"] = export_pong_path
  end

  def with_record_file
    Dir.mktmpdir do |dir|
      record_file = File.join dir, "record.json"
      ENV["FAKE_VIBE_RECORD_FILE"] = record_file
      yield dir
      JSON.parse File.read(record_file)
    end
  end

  def chat_instance model: "devstral-2"
    RubyLLM.chat model: model, provider: :mistral_vibe
  end

  def message_entry role:, text:, outcome: nil
    entry = {"type" => "message", "role" => role, "content" => [{"type" => "text", "text" => text}]}
    entry["outcome"] = outcome if outcome
    entry
  end

  def assistant_history text
    JSON.generate [message_entry(role: "assistant", text: text, outcome: {"type" => "committed"})]
  end

  describe "provider registration and metadata" do
    it "resolves :mistral_vibe to MistralVibe" do
      expect(RubyLLM::Provider.resolve(:mistral_vibe)).to eq(described_class)
    end

    it "marks the provider as local" do
      expect(described_class.local?).to be(true)
    end

    it "assumes models exist" do
      expect(described_class.assume_models_exist?).to be(true)
    end

    it "requires no configuration keys" do
      expect(described_class.configuration_requirements).to eq([])
    end

    it "builds a RubyLLM::Chat without HTTP calls" do
      expect(chat_instance).to be_a(RubyLLM::Chat)
    end

    it "assigns the requested model id to the chat" do
      expect(chat_instance.model.id).to eq("devstral-2")
    end

    it "exposes local api_base" do
      expect(described_class.new(RubyLLM.config).api_base).to eq("http://127.0.0.1")
    end

    it "exposes empty headers" do
      expect(described_class.new(RubyLLM.config).headers).to eq({})
    end

    it "exposes empty list_models" do
      expect(described_class.new(RubyLLM.config).list_models).to eq([])
    end
  end

  describe "process execution and model selection" do
    it "returns the CLI response content" do
      response = nil
      with_record_file { response = chat_instance.ask "Reply with exactly: pong" }
      expect(response.content).to eq("pong")
    end

    it "passes expected headless CLI flags" do
      record = with_record_file { chat_instance.ask "Reply with exactly: pong" }
      expect(record["argv"]).to include(
        "--prompt-file", "--output", "json", "--output-dir", "--model", "devstral-2"
      )
    end

    it "runs inside a temporary working directory by default" do
      record = with_record_file { chat_instance.ask "Reply with exactly: pong" }
      expect(record["cwd"]).not_to eq(Dir.pwd)
    end

    it "leaves VIBE_HOME unset by default" do
      record = with_record_file { chat_instance.ask "Reply with exactly: pong" }
      expect(record["vibe_home"]).to be(nil)
    end

    it "falls back to VIBE_MODEL when model id is empty" do
      ENV["VIBE_MODEL"] = "fallback-alias"
      provider = described_class.new RubyLLM.config
      model = RubyLLM::Model.new id: "", name: "", provider: "mistral_vibe"
      messages = [RubyLLM::Message.new(role: :user, content: "Hi")]
      record = with_record_file do
        provider.complete messages, tools: [], temperature: nil, model: model
      end
      expect(record["argv"][record["argv"].index("--model") + 1]).to eq("fallback-alias")
    end
  end

  describe "non-streaming completion, tokens, and system prompt" do
    def export_payload
      {
        "outcome" => "finished",
        "stop_reason" => nil,
        "usage" => {"input_tokens" => 100, "cached_input_tokens" => 20, "output_tokens" => 50},
        "cost_usd" => 0.0042
      }
    end

    it "returns an assistant RubyLLM::Message" do
      ENV["FAKE_VIBE_EXPORT_JSON"] = JSON.generate export_payload
      expect(chat_instance.ask("Hello")).to be_a(RubyLLM::Message)
    end

    it "sets role, content, and finish_reason on the returned message" do
      ENV["FAKE_VIBE_EXPORT_JSON"] = JSON.generate export_payload
      response = chat_instance.ask "Hello"
      actual = [response.role, response.content, response.finish_reason]
      expect(actual).to eq([:assistant, "pong", :stop])
    end

    it "populates token counts and reported_cost from export.json" do
      ENV["FAKE_VIBE_EXPORT_JSON"] = JSON.generate export_payload
      tokens = chat_instance.ask("Hello").tokens
      actual = [tokens.input, tokens.cache_read, tokens.output, tokens.reported_cost]
      expect(actual).to eq([100, 20, 50, 0.0042])
    end

    it "passes --system-prompt-file when system instructions are present" do
      record = with_record_file { chat_instance.with_instructions("Be concise.").ask "Hi" }
      expect(record["argv"]).to include("--system-prompt-file")
    end

    it "writes system instructions to the system prompt file" do
      record = with_record_file { chat_instance.with_instructions("Be concise.").ask "Hi" }
      expect(record["system_prompt"]).to eq("Be concise.")
    end

    it "skips discarded assistant outcomes and uses the committed message" do
      history = [
        message_entry(role: "assistant", text: "bad", outcome: {"type" => "discarded"}),
        message_entry(role: "assistant", text: "ok", outcome: {"type" => "committed"})
      ]
      ENV["FAKE_VIBE_JSON_OUTPUT"] = JSON.generate history
      expect(chat_instance.ask("Hi").content).to eq("ok")
    end
  end

  describe "streaming" do
    def setup_stream_ndjson
      entries = [
        message_entry(role: "user", text: "Stream"),
        message_entry(role: "assistant", text: "pong", outcome: {"type" => "committed"})
      ]
      lines = entries.map { |entry| JSON.generate entry }
      ENV["FAKE_VIBE_STREAM_OUTPUT"] = "#{lines.join "\n"}\n"
    end

    it "yields RubyLLM::Chunk objects" do
      setup_stream_ndjson
      chunks = []
      chat_instance.ask("Stream") { |chunk| chunks << chunk }
      expect(chunks).to contain_exactly(an_instance_of(RubyLLM::Chunk))
    end

    it "yields chunk content matching the non-streamed response" do
      setup_stream_ndjson
      chunks = []
      streamed = chat_instance.ask("Stream") { |chunk| chunks << chunk }
      expect(chunks.map(&:content).join).to eq(streamed.content)
    end

    it "returns a final Message matching the non-streamed tokens" do
      setup_stream_ndjson
      streamed = chat_instance.ask("Stream") { |_chunk| nil }
      non_streamed = chat_instance.ask "Stream"
      expect(streamed.tokens.input).to eq(non_streamed.tokens.input)
    end

    it "raises Error on an empty stream" do
      ENV["FAKE_VIBE_STREAM_OUTPUT"] = ""
      expect { chat_instance.ask("Stream") { |_chunk| nil } }
        .to raise_error(RubyLLM::Providers::MistralVibe::Error, /without yielding any events/)
    end
  end

  describe "structured output" do
    let :schema do
      {
        type: "object",
        required: ["count"],
        properties: {count: {type: "integer"}},
        additionalProperties: false
      }
    end

    it "embeds the JSON schema instructions in the prompt" do
      ENV["FAKE_VIBE_JSON_OUTPUT"] = assistant_history "```json\n{\"count\": 3}\n```"
      record = with_record_file { chat_instance.with_schema(schema).ask "Count" }
      expect(record["prompt"]).to include("Respond with only valid JSON matching this schema")
    end

    it "strips markdown fences, validates, and populates response.parsed" do
      ENV["FAKE_VIBE_JSON_OUTPUT"] = assistant_history "```json\n{\"count\": 3}\n```"
      response = chat_instance.with_schema(schema).ask "Count"
      expect(response.parsed).to eq({"count" => 3})
    end

    it "raises Error when response is invalid JSON" do
      ENV["FAKE_VIBE_JSON_OUTPUT"] = assistant_history "not json"
      expect { chat_instance.with_schema(schema).ask "Count" }
        .to raise_error(RubyLLM::Providers::MistralVibe::Error, /invalid JSON/)
    end

    it "raises Error naming schema validation failures when JSON violates schema" do
      ENV["FAKE_VIBE_JSON_OUTPUT"] = assistant_history '{"count": "wrong"}'
      expect { chat_instance.with_schema(schema).ask "Count" }
        .to raise_error(RubyLLM::Providers::MistralVibe::Error, %r(schema validation.*/count))
    end
  end

  describe "connector filtering and effect visibility" do
    def effect_history
      [
        {
          "id" => "eff-1",
          "type" => "effect",
          "detail" => {"toolName" => "connector_github_search", "input" => {"q" => "ruby"}}
        },
        message_entry(role: "assistant", text: "Found", outcome: {"type" => "committed"})
      ]
    end

    it "maps enabled_tools and disabled_tools to repeatable CLI flags" do
      record = with_record_file do
        chat_instance.with_provider_options(
          mistral_vibe: {enabled_tools: ["bash*", "re:^connector_"], disabled_tools: ["bash_rm"]}
        ).ask "Run"
      end
      expect(record["argv"].each_cons(2).to_a).to include(
        ["--enabled-tools", "bash*"],
        ["--enabled-tools", "re:^connector_"],
        ["--disabled-tools", "bash_rm"]
      )
    end

    it "leaves tool_calls empty when effect entries are present" do
      ENV["FAKE_VIBE_JSON_OUTPUT"] = JSON.generate effect_history
      expect(chat_instance.ask("Search").tool_calls).to be_empty
    end

    it "records effect entries in raw[:effects]" do
      ENV["FAKE_VIBE_JSON_OUTPUT"] = JSON.generate effect_history
      expect(chat_instance.ask("Search").raw[:effects]).to contain_exactly(
        include(id: "eff-1", toolName: "connector_github_search")
      )
    end
  end

  describe "global configuration options and VIBE_HOME" do
    def run_with_configured_options
      with_record_file do |dir|
        workdir = File.join(dir, "work").tap { |path| Dir.mkdir path }
        vibe_home = File.join(dir, "vibe_home").tap { |path| Dir.mkdir path }
        apply_full_config workdir, vibe_home
        chat_instance.ask "Configured"
      end
    end

    def apply_full_config workdir, vibe_home
      RubyLLM.configure do |config|
        config.mistral_vibe_working_directory = workdir
        config.mistral_vibe_timeout = 30
        config.mistral_vibe_max_turns = 5
        config.mistral_vibe_max_tokens = 2048
        config.mistral_vibe_max_price = 0.5
        config.mistral_vibe_time_limit = 60
        config.mistral_vibe_vibe_home = vibe_home
      end
    end

    it "applies configured working_directory" do
      record = run_with_configured_options
      expect(File.basename(record["cwd"])).to eq("work")
    end

    it "applies configured VIBE_HOME" do
      record = run_with_configured_options
      expect(File.basename(record["vibe_home"])).to eq("vibe_home")
    end

    it "applies configured limit flags" do
      record = run_with_configured_options
      expect(record["argv"].each_cons(2).to_a).to include(
        ["--max-turns", "5"],
        ["--max-tokens", "2048"],
        ["--max-price", "0.5"],
        ["--time-limit", "60"]
      )
    end
  end

  describe "error handling and unsupported features" do
    it "raises Error with install hint on ENOENT" do
      RubyLLM.configure { |config| config.mistral_vibe_cli_path = "/nonexistent/vibe-cli" }
      expect { chat_instance.ask "Hi" }
        .to raise_error(RubyLLM::Providers::MistralVibe::Error, /mistral_vibe_cli_path/)
    end

    {
      1 => %r(usage/config error \(exit 1\)),
      2 => /infrastructure failure \(exit 2\)/,
      3 => /limit or refusal stop \(exit 3\).*stop_reason=max_turns/,
      4 => /aborted \(exit 4\)/
    }.each do |code, pattern|
      it "maps exit code #{code} to descriptive Error" do
        ENV["FAKE_VIBE_EXIT_CODE"] = code.to_s
        ENV["FAKE_VIBE_STDERR"] = "boom"
        ENV["FAKE_VIBE_EXPORT_JSON"] = JSON.generate({"stop_reason" => "max_turns"}) if code == 3
        expect { chat_instance.ask "Fail" }
          .to raise_error(RubyLLM::Providers::MistralVibe::Error, pattern)
      end
    end

    it "terminates process group and raises TimeoutError on wall-clock timeout" do
      ENV["FAKE_VIBE_SLEEP"] = "2"
      RubyLLM.configure { |config| config.mistral_vibe_timeout = 0.1 }
      expect { chat_instance.ask "Slow" }
        .to raise_error(RubyLLM::Providers::MistralVibe::TimeoutError)
    end

    it "raises Error when CLI version is below 3.0.0" do
      ENV["FAKE_VIBE_VERSION"] = "vibe 2.9.0"
      expect { chat_instance.ask "Hi" }
        .to raise_error(RubyLLM::Providers::MistralVibe::Error, /3\.0\.0 or newer/)
    end

    {
      tools: {tools: [Object.new], temperature: nil},
      temperature: {tools: [], temperature: 0.5},
      thinking: {tools: [], temperature: nil, thinking: Object.new},
      headers: {tools: [], temperature: nil, headers: {"X-Test" => "1"}}
    }.each do |feature, opts|
      it "raises UnsupportedFeatureError for #{feature}" do
        provider = described_class.new RubyLLM.config
        model = RubyLLM::Model.new id: "devstral-2", name: "devstral-2", provider: "mistral_vibe"
        messages = [RubyLLM::Message.new(role: :user, content: "Hi")]
        expect { provider.complete messages, model: model, **opts }
          .to raise_error(RubyLLM::Providers::MistralVibe::UnsupportedFeatureError)
      end
    end

    it "raises UnsupportedFeatureError for unknown provider_options keys" do
      expect { chat_instance.with_provider_options(mistral_vibe: {bogus_key: true}).ask "Hi" }
        .to raise_error(RubyLLM::Providers::MistralVibe::UnsupportedFeatureError, /bogus_key/)
    end

    it "raises UnsupportedFeatureError for tool-role messages" do
      provider = described_class.new RubyLLM.config
      model = RubyLLM::Model.new id: "devstral-2", name: "devstral-2", provider: "mistral_vibe"
      messages = [RubyLLM::Message.new(role: :tool, content: "result")]
      expect { provider.complete messages, tools: [], temperature: nil, model: model }
        .to raise_error(RubyLLM::Providers::MistralVibe::UnsupportedFeatureError, /Tool-result/)
    end
  end
end
