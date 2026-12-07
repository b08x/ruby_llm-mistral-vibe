# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe RubyLLM::Providers::MistralVibe do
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
      config.mistral_vibe_cli_path = SPEC_ROOT.join("fixtures/fake_vibe").to_s
      %i[
        working_directory timeout max_turns max_tokens max_price time_limit vibe_home
      ].each { |key| config.public_send "mistral_vibe_#{key}=", nil }
    end
    ENV["FAKE_VIBE_JSON_FILE"] = SPEC_ROOT.join("fixtures/vibe_json_pong.json").to_s
    ENV["FAKE_VIBE_STREAM_FILE"] = SPEC_ROOT.join("fixtures/vibe_streaming_pong.ndjson").to_s
    ENV["FAKE_VIBE_EXPORT_FILE"] = SPEC_ROOT.join("fixtures/vibe_export_pong.json").to_s
  end

  def build_model
    RubyLLM::Model.new id: "devstral-2", name: "devstral-2", provider: "mistral_vibe"
  end

  def build_provider
    described_class.new RubyLLM.config
  end

  def user_messages
    [RubyLLM::Message.new(role: :user, content: "Hi")]
  end

  def chat_instance
    RubyLLM.chat model: "devstral-2", provider: :mistral_vibe
  end

  def message_entry role:, text:, outcome: nil
    entry = {"type" => "message", "role" => role, "content" => [{"type" => "text", "text" => text}]}
    entry["outcome"] = outcome if outcome
    entry
  end

  def assistant_history text
    JSON.generate [message_entry(role: "assistant", text: text, outcome: {"type" => "committed"})]
  end

  def with_custom_cli script_body
    Dir.mktmpdir do |dir|
      cli_path = File.join dir, "custom_vibe"
      File.write cli_path, script_body
      File.chmod 0o755, cli_path
      RubyLLM.configure { |config| config.mistral_vibe_cli_path = cli_path }
      yield cli_path
    end
  end

  def with_vanishing_cli
    script = <<~SH
      #!/usr/bin/env sh
      if [ "$1" = "--version" ]; then echo "vibe 3.0.4"; exit 0; fi
      echo '[{"type":"message","role":"assistant","content":[{"type":"text","text":"ok"}]}]'
    SH
    with_custom_cli script do |cli_path|
      prov = build_provider
      prov.complete user_messages, tools: [], temperature: nil, model: build_model
      File.delete cli_path
      yield prov
    end
  end

  def run_ignoring_error **extra
    build_provider.complete user_messages, tools: [], temperature: nil, model: build_model, **extra
  rescue RubyLLM::Providers::MistralVibe::Error
    nil
  end

  describe "before_request hooks and Accounting::Usage::Tracker" do
    it "invokes before_request hooks with the built request before execution" do
      seen = []
      hook = -> req { seen << req }
      build_provider.complete(
        user_messages,
        tools: [],
        temperature: nil,
        model: build_model,
        before_request: [hook]
      )
      expect(seen).to contain_exactly(include(model: "devstral-2", prompt: "Hi"))
    end

    it "records succeeded usage via usage_recorder on completion" do
      recorded = []
      build_provider.complete(
        user_messages,
        tools: [],
        temperature: nil,
        model: build_model,
        usage_recorder: -> entry { recorded << entry }
      )
      expect(recorded).to contain_exactly(have_attributes(status: :succeeded))
    end

    it "records failed usage via usage_recorder when CLI exits non-zero" do
      recorded = []
      ENV["FAKE_VIBE_EXIT_CODE"] = "2"
      run_ignoring_error usage_recorder: -> entry { recorded << entry }
      expect(recorded).to contain_exactly(have_attributes(status: :failed))
    end

    it "records failed usage via usage_recorder when ENOENT occurs after version check" do
      recorded = []
      with_vanishing_cli do |prov|
        prov.complete(
          user_messages,
          tools: [],
          temperature: nil,
          model: build_model,
          usage_recorder: -> entry { recorded << entry }
        )
      rescue RubyLLM::Providers::MistralVibe::Error
        nil
      end
      expect(recorded).to contain_exactly(have_attributes(status: :failed))
    end
  end

  describe "unsupported RubyLLM request options and attachments" do
    {
      max_output_tokens: 100,
      citations: true,
      caching: {enabled: true},
      provider_tools: [:web_search],
      compaction: {enabled: true},
      end_user: "user-123",
      tool_prefs: {choice: "auto"}
    }.each do |key, value|
      it "raises UnsupportedFeatureError when #{key} is provided" do
        call = lambda do
          build_provider.complete(
            user_messages, tools: [], temperature: nil, model: build_model, key => value
          )
        end
        expect(&call).to raise_error(
          RubyLLM::Providers::MistralVibe::UnsupportedFeatureError, /#{key}/
        )
      end
    end

    it "allows falsy citations, empty provider_tools, and empty tool_prefs" do
      response = build_provider.complete(
        user_messages,
        tools: [],
        temperature: nil,
        model: build_model,
        citations: false,
        provider_tools: [],
        tool_prefs: {}
      )
      expect(response.content).to eq("pong")
    end

    it "raises UnsupportedFeatureError when a message has attachments" do
      attachment = RubyLLM::Attachment.new __FILE__
      msg = RubyLLM::Message.new role: :user, content: "Hi", attachments: [attachment]
      expect { build_provider.complete [msg], tools: [], temperature: nil, model: build_model }
        .to raise_error(RubyLLM::Providers::MistralVibe::UnsupportedFeatureError, /Attachments/)
    end
  end

  describe "provider_options and timeout validation" do
    it "raises ArgumentError when provider_options is not a Hash" do
      expect { RubyLLM::MistralVibe::Options.resolve "bad", RubyLLM.config }
        .to raise_error(ArgumentError, /must be a Hash/)
    end

    it "raises ArgumentError when :mistral_vibe value is not a Hash" do
      expect { RubyLLM::MistralVibe::Options.resolve({mistral_vibe: "bad"}, RubyLLM.config) }
        .to raise_error(ArgumentError, /must be a Hash/)
    end

    it "raises UnsupportedFeatureError for non-mistral_vibe top-level provider_options keys" do
      expect { RubyLLM::MistralVibe::Options.resolve({openai: {}}, RubyLLM.config) }
        .to raise_error(RubyLLM::Providers::MistralVibe::UnsupportedFeatureError, /openai/)
    end

    [0, -5, "not-a-number", Float::INFINITY].each do |bad_timeout|
      it "raises ArgumentError for invalid timeout #{bad_timeout.inspect}" do
        RubyLLM.configure { |config| config.mistral_vibe_timeout = bad_timeout }
        expect { RubyLLM::MistralVibe::Options.resolve({}, RubyLLM.config) }
          .to raise_error(ArgumentError, /timeout/)
      end
    end

    it "expands relative vibe_home paths in environment" do
      env = RubyLLM::MistralVibe::CommandBuilder.environment vibe_home: "relative_vibe_home"
      expect(env).to eq("VIBE_HOME" => File.expand_path("relative_vibe_home"))
    end
  end

  describe "multi-turn transcript formatting" do
    it "serializes multi-turn conversation as JSON transcript in prompt" do
      Dir.mktmpdir do |dir|
        record_file = File.join dir, "record.json"
        ENV["FAKE_VIBE_RECORD_FILE"] = record_file
        messages = [
          RubyLLM::Message.new(role: :user, content: "First"),
          RubyLLM::Message.new(role: :assistant, content: "Reply"),
          RubyLLM::Message.new(role: :user, content: "Second")
        ]
        build_provider.complete messages, tools: [], temperature: nil, model: build_model
        prompt = JSON.parse(File.read(record_file))["prompt"]
        expect(prompt).to include("Continue the conversation below", "\"role\": \"assistant\"")
      end
    end
  end

  describe "working directory and CLI version checks" do
    it "raises Error when configured working_directory does not exist" do
      RubyLLM.configure { |config| config.mistral_vibe_working_directory = "/nonexistent/vibe_dir" }
      expect { chat_instance.ask "Hi" }
        .to raise_error(RubyLLM::Providers::MistralVibe::Error, /does not exist/)
    end

    it "accepts exact minimum CLI version 3.0.0" do
      ENV["FAKE_VIBE_VERSION"] = "vibe 3.0.0"
      expect(chat_instance.ask("Hi").content).to eq("pong")
    end

    it "raises Error when --version exits non-zero" do
      with_custom_cli <<~SH do
        #!/usr/bin/env sh
        echo "broken" >&2
        exit 1
      SH
        expect { chat_instance.ask "Hi" }
          .to raise_error(RubyLLM::Providers::MistralVibe::Error, /Could not determine Vibe CLI/)
      end
    end

    it "raises Error when --version output has no semantic version" do
      ENV["FAKE_VIBE_VERSION"] = "vibe dev-snapshot"
      expect { chat_instance.ask "Hi" }
        .to raise_error(RubyLLM::Providers::MistralVibe::Error, /Could not parse Vibe CLI version/)
    end
  end

  describe "exit codes, finish_reason, and export.json edge cases" do
    it "omits stop_reason note on exit 3 when export.json has no stop_reason" do
      ENV["FAKE_VIBE_EXIT_CODE"] = "3"
      ENV["FAKE_VIBE_STDERR"] = "refused"
      ENV["FAKE_VIBE_EXPORT_JSON"] = "{}"
      expect { chat_instance.ask "Fail" }
        .to raise_error(RubyLLM::Providers::MistralVibe::Error, /\A.*exit 3\): refused\z/)
    end

    it "maps unexpected non-zero exit codes with status number" do
      ENV["FAKE_VIBE_EXIT_CODE"] = "5"
      ENV["FAKE_VIBE_STDERR"] = "weird"
      expect { chat_instance.ask "Fail" }
        .to raise_error(RubyLLM::Providers::MistralVibe::Error, /status 5: weird/)
    end

    it "maps non-standard stop_reason from export.json to finish_reason" do
      ENV["FAKE_VIBE_EXPORT_JSON"] = JSON.generate({"stop_reason" => "length"})
      expect(chat_instance.ask("Hi").finish_reason).to eq(:length)
    end

    it "falls back gracefully when export.json is malformed JSON" do
      ENV["FAKE_VIBE_EXPORT_JSON"] = "{not valid json"
      response = chat_instance.ask "Hi"
      expect([response.content, response.tokens.input]).to eq(["pong", nil])
    end
  end

  describe "history parsing and streaming edge cases" do
    it "raises Error when --output json returns a JSON object instead of an array" do
      ENV["FAKE_VIBE_JSON_OUTPUT"] = '{"type":"message"}'
      expect { chat_instance.ask "Hi" }
        .to raise_error(RubyLLM::Providers::MistralVibe::Error, /must be an array/)
    end

    it "raises Error when --output json returns invalid JSON" do
      ENV["FAKE_VIBE_JSON_OUTPUT"] = "not-json"
      expect { chat_instance.ask "Hi" }
        .to raise_error(RubyLLM::Providers::MistralVibe::Error, /emitted invalid JSON/)
    end

    it "raises Error when all assistant messages are discarded" do
      history = [message_entry(role: "assistant", text: "nope", outcome: {"type" => "discarded"})]
      ENV["FAKE_VIBE_JSON_OUTPUT"] = JSON.generate history
      expect { chat_instance.ask "Hi" }
        .to raise_error(RubyLLM::Providers::MistralVibe::Error, /without a final response/)
    end

    it "raises Error on malformed NDJSON line during streaming" do
      ENV["FAKE_VIBE_STREAM_OUTPUT"] = "{broken ndjson\n"
      expect { chat_instance.ask("Stream") { |_chunk| nil } }
        .to raise_error(RubyLLM::Providers::MistralVibe::Error, /invalid NDJSON/)
    end

    it "skips discarded assistant entries and records effects in streaming mode" do
      entries = [
        {"id" => "eff-s1", "type" => "effect", "toolName" => "bash", "input" => {"cmd" => "ls"}},
        message_entry(role: "assistant", text: "discarded", outcome: {"type" => "discarded"}),
        message_entry(role: "assistant", text: "kept", outcome: {"type" => "committed"})
      ]
      lines = entries.map { |entry| JSON.generate entry }
      ENV["FAKE_VIBE_STREAM_OUTPUT"] = lines.join "\n"
      chunks = []
      response = chat_instance.ask("Stream") { |chunk| chunks << chunk.content }
      expect([chunks, response.content, response.raw[:effects].size]).to eq([["kept"], "kept", 1])
    end
  end

  describe "structured output edge cases" do
    def object_schema
      {
        type: "object",
        required: ["count"],
        properties: {count: {type: "integer"}},
        additionalProperties: false
      }
    end

    it "accepts clean unfenced JSON" do
      ENV["FAKE_VIBE_JSON_OUTPUT"] = assistant_history '{"count": 7}'
      expect(chat_instance.with_schema(object_schema).ask("Count").parsed).to eq({"count" => 7})
    end

    it "strips plain ``` fences without json language tag" do
      ENV["FAKE_VIBE_JSON_OUTPUT"] = assistant_history "```\n{\"count\": 9}\n```"
      expect(chat_instance.with_schema(object_schema).ask("Count").parsed).to eq({"count" => 9})
    end

    it "formats root pointer '/' on top-level schema validation failure" do
      ENV["FAKE_VIBE_JSON_OUTPUT"] = assistant_history "[1, 2]"
      expect { chat_instance.with_schema(object_schema).ask "Count" }
        .to raise_error(RubyLLM::Providers::MistralVibe::Error, %r(/:\s))
    end
  end

  describe "timeout escalation (TERM -> KILL) and post-EOF wait_for_exit" do
    it "escalates SIGTERM to SIGKILL when subprocess traps TERM" do
      with_custom_cli <<~RUBY do
        #!/usr/bin/env ruby
        if ARGV.include?("--version")
          puts "vibe 3.0.4"
          exit 0
        end
        Signal.trap("TERM") {}
        sleep 10
      RUBY
        RubyLLM.configure { |config| config.mistral_vibe_timeout = 0.1 }
        expect { chat_instance.ask "Trap" }
          .to raise_error(RubyLLM::Providers::MistralVibe::TimeoutError)
      end
    end

    it "raises TimeoutError in wait_for_exit when stdout/stderr close before process exits" do
      with_custom_cli <<~SH do
        #!/usr/bin/env sh
        if [ "$1" = "--version" ]; then
          echo "vibe 3.0.4"
          exit 0
        fi
        exec 1>&- 2>&-
        sleep 5
      SH
        RubyLLM.configure { |config| config.mistral_vibe_timeout = 0.4 }
        expect { chat_instance.ask "EarlyEOF" }
          .to raise_error(RubyLLM::Providers::MistralVibe::TimeoutError, /timed out after/)
      end
    end
  end
end
