# frozen_string_literal: true

lib_dir = File.expand_path "../lib", __dir__
$LOAD_PATH.unshift lib_dir unless $LOAD_PATH.include? lib_dir
require "ruby_llm-mistral_vibe"

RubyLLM.configure do |config|
  config.mistral_vibe_timeout = 300
  config.mistral_vibe_max_turns = 10
  config.mistral_vibe_max_tokens = 16_000
  config.mistral_vibe_max_price = 1.0
  config.mistral_vibe_time_limit = 120
  config.mistral_vibe_vibe_home = nil
end

model = ENV.fetch "VIBE_MODEL", "mistral-small"
chat = RubyLLM.chat model: model, provider: :mistral_vibe
response = chat.ask "Reply with exactly: configured"

puts response.content
