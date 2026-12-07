# frozen_string_literal: true

require_relative "lib/ruby_llm/mistral_vibe/version"

Gem::Specification.new do |spec|
  spec.name = "ruby_llm-mistral_vibe"
  spec.version = RubyLLM::MistralVibe::VERSION
  spec.authors = ["Robert Pannick"]
  spec.email = ["rwpannick@gmail.com"]
  spec.summary = "Local RubyLLM provider backed by the Mistral Vibe CLI"
  spec.description = "Registers a :mistral_vibe provider for RubyLLM using headless `vibe -p`."
  spec.homepage = "https://github.com/b08x/ruby_llm-mistral_vibe"
  spec.license = "MIT"

  spec.metadata = {"rubygems_mfa_required" => "true"}

  spec.required_ruby_version = ">= 3.2"

  spec.add_dependency "json_schemer", ">= 2.0", "< 3.0"
  spec.add_dependency "ruby_llm", ">= 2.1.1"

  spec.extra_rdoc_files = Dir["README*", "LICENSE*"]
  spec.files = Dir["*.gemspec", "lib/**/*"]
end
