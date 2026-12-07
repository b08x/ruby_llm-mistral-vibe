# frozen_string_literal: true

lib_dir = File.expand_path "../lib", __dir__
$LOAD_PATH.unshift lib_dir unless $LOAD_PATH.include? lib_dir
require "ruby_llm-mistral_vibe"

# NOTE: `vibe --output streaming` emits per-completed-entry NDJSON chunks
# rather than token-by-token deltas.
model = ENV.fetch "VIBE_MODEL", "mistral-small"
chat = RubyLLM.chat model: model, provider: :mistral_vibe

response = chat.ask("List three short facts about Ruby.") { |chunk| print chunk.content }

puts
puts "Tokens: #{response.tokens.to_h}"
