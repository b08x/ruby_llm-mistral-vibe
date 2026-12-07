# frozen_string_literal: true

lib_dir = File.expand_path "../lib", __dir__
$LOAD_PATH.unshift lib_dir unless $LOAD_PATH.include? lib_dir
require "ruby_llm-mistral_vibe"

model = ENV.fetch "VIBE_MODEL", "mistral-small"
chat = RubyLLM.chat model: model, provider: :mistral_vibe
response = chat.ask "Reply with exactly: pong"

puts response.content
puts response.tokens.to_h
