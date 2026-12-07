# frozen_string_literal: true

lib_dir = File.expand_path "../lib", __dir__
$LOAD_PATH.unshift lib_dir unless $LOAD_PATH.include? lib_dir
require "ruby_llm-mistral_vibe"

model = ENV.fetch "VIBE_MODEL", "mistral-small"
chat = RubyLLM.chat(model: model, provider: :mistral_vibe)
              .with_instructions("You are a concise Ruby tutor. Reply in one short sentence.")

first = chat.ask "Remember the secret word: marimba. Reply with OK."
puts "Turn 1: #{first.content}"

second = chat.ask "What was the secret word?"
puts "Turn 2: #{second.content}"
