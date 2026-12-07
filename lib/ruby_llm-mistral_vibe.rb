# frozen_string_literal: true

require "json_schemer"
require "ruby_llm"
require_relative "ruby_llm/mistral_vibe/version"
require_relative "ruby_llm/providers/mistral_vibe"

unless RubyLLM::Provider.resolve :mistral_vibe
  RubyLLM::Provider.register :mistral_vibe, RubyLLM::Providers::MistralVibe
end
