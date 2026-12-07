# frozen_string_literal: true

lib_dir = File.expand_path "../lib", __dir__
$LOAD_PATH.unshift lib_dir unless $LOAD_PATH.include? lib_dir
require "ruby_llm-mistral_vibe"

model = ENV.fetch "VIBE_MODEL", "mistral-small"
chat = RubyLLM.chat(model: model, provider: :mistral_vibe).with_provider_options(
  mistral_vibe: {
    enabled_tools: ["bash*"],
    disabled_tools: ["bash_rm"]
  }
)

response = chat.ask "Reply with your status in one short sentence."

puts response.content
puts "Effects: #{response.raw[:effects].inspect}"
puts "Tool calls: #{response.tool_calls.inspect}"
