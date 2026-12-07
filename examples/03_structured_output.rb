# frozen_string_literal: true

lib_dir = File.expand_path "../lib", __dir__
$LOAD_PATH.unshift lib_dir unless $LOAD_PATH.include? lib_dir
require "ruby_llm-mistral_vibe"

model = ENV.fetch "VIBE_MODEL", "mistral-small"
schema = {
  type: "object",
  required: %w[language count],
  properties: {
    language: {type: "string"},
    count: {type: "integer"}
  },
  additionalProperties: false
}

chat = RubyLLM.chat model: model, provider: :mistral_vibe
response = chat.with_schema(schema).ask("Return language 'Ruby' and count 3.")

p response.parsed
