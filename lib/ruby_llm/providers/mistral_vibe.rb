# frozen_string_literal: true

require_relative "../mistral_vibe/execution"
require_relative "../mistral_vibe/options"
require_relative "../mistral_vibe/parser"
require_relative "../mistral_vibe/request_builder"
require_relative "../mistral_vibe/runner"
require_relative "../mistral_vibe/structured_output"

module RubyLLM
  module Providers
    # Local RubyLLM provider backed by the Mistral Vibe CLI (`vibe -p` / `--prompt-file`).
    class MistralVibe < Provider
      protocol :mistral_vibe, ::RubyLLM::Protocol

      class Error < RubyLLM::Error; end
      class TimeoutError < Error; end
      class UnsupportedFeatureError < Error; end

      def self.local?
        true
      end

      def self.assume_models_exist?
        true
      end

      def self.configuration_options
        %i[
          mistral_vibe_cli_path
          mistral_vibe_working_directory
          mistral_vibe_timeout
          mistral_vibe_max_turns
          mistral_vibe_max_tokens
          mistral_vibe_max_price
          mistral_vibe_time_limit
          mistral_vibe_vibe_home
        ]
      end

      def self.configuration_requirements
        []
      end

      def api_base
        "http://127.0.0.1"
      end

      def headers
        {}
      end

      def list_models
        []
      end

      def complete(messages, **params, &)
        RubyLLM::MistralVibe::RequestBuilder.validate! params
        options, request = prepare_execution messages, params
        tracker = build_tracker params[:model], params[:usage_recorder]
        execute_with_tracker request, options: options, tracker: tracker, &
      rescue Errno::ENOENT => error
        handle_enoent tracker, error
      rescue StandardError => error
        tracker.fail_pending error if tracker
        raise
      end

      private

      def prepare_execution messages, params
        options = RubyLLM::MistralVibe::Options.resolve(
          params.fetch(:provider_options, {}), @config
        )
        request = RubyLLM::MistralVibe::RequestBuilder.build(
          messages, model: params[:model], schema: params[:schema]
        )
        params.fetch(:before_request, []).each { |hook| hook.call request }
        [options, request]
      end

      def runner
        @runner ||= RubyLLM::MistralVibe::Runner.new
      end

      def build_tracker model, usage_recorder
        Accounting::Usage::Tracker.new(
          operation: :chat,
          provider: self,
          model: model,
          config: @config,
          on_finish: usage_recorder
        )
      end

      def execute_with_tracker request, options:, tracker:, &stream
        runner.with_working_directory options do |working_directory|
          runner.ensure_cli_compatible! working_directory, options
          tracker.start
          context = {runner: runner, working_directory: working_directory, options: options}
          response = RubyLLM::MistralVibe::Execution.run request, context: context, &stream
          tracker.succeed response
        end
      end

      def handle_enoent tracker, error
        tracker.fail_pending error if tracker
        fail Error,
             "Could not execute Vibe CLI: #{error.message}. " \
             "Install it or set mistral_vibe_cli_path."
      end
    end
  end
end
