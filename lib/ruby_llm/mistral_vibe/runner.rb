# frozen_string_literal: true

require "rubygems/version"
require "tmpdir"

require_relative "command_builder"
require_relative "process_io"

module RubyLLM
  module MistralVibe
    # Coordinates working directories, CLI version checks, and process execution.
    class Runner
      MINIMUM_CLI_VERSION = "3.0.0"

      def initialize
        @verified_versions = {}
      end

      def with_working_directory options
        if options[:working_directory]
          directory = File.expand_path options[:working_directory]
          unless Dir.exist? directory
            fail RubyLLM::Providers::MistralVibe::Error,
                 "Mistral Vibe working directory does not exist: #{directory}"
          end

          yield directory
        else
          Dir.mktmpdir("ruby-llm-mistral-vibe-") { |dir| yield dir }
        end
      end

      def ensure_cli_compatible! working_directory, options
        key = [options[:cli_path].to_s, options[:vibe_home].to_s]
        return if @verified_versions.key? key

        stdout, stderr, status = capture(
          [options[:cli_path], "--version"],
          working_directory: working_directory,
          options: options
        )
        version = parse_version! [stdout, stderr].reject(&:empty?).join("\n").strip, status
        @verified_versions[key] = version
      end

      def build_command request:, context:, options:
        CommandBuilder.build request: request, context: context, options: options
      end

      def capture command, working_directory:, options:
        ProcessIo.capture(
          command,
          working_directory: working_directory,
          process_opts: process_opts(options)
        )
      end

      def stream_lines command, working_directory:, options:, &on_line
        ProcessIo.stream_lines(
          command,
          working_directory: working_directory,
          process_opts: process_opts(options),
          &on_line
        )
      end

      def raise_invocation_error! status, stderr:, export: {}
        detail = [
          export["error"],
          stderr.to_s.strip
        ].compact.reject(&:empty?).first || "no error details"
        message = CommandBuilder.format_exit_error status.exitstatus, detail, export
        fail RubyLLM::Providers::MistralVibe::Error, message
      end

      private

      def process_opts options
        {env: CommandBuilder.environment(options), timeout: options[:timeout]}
      end

      def parse_version! output, status
        unless status.success?
          fail RubyLLM::Providers::MistralVibe::Error,
               "Could not determine Vibe CLI version: #{output}"
        end

        version = extract_version! output
        check_minimum_version! version
        version
      end

      def extract_version! output
        version = output[/\d+\.\d+\.\d+/]
        return version if version

        fail RubyLLM::Providers::MistralVibe::Error,
             "Could not parse Vibe CLI version from: #{output}"
      end

      def check_minimum_version! version
        return if Gem::Version.new(version) >= Gem::Version.new(MINIMUM_CLI_VERSION)

        message = "Vibe CLI #{version} is unsupported; " \
                  "version #{MINIMUM_CLI_VERSION} or newer is required"
        fail RubyLLM::Providers::MistralVibe::Error, message
      end
    end
  end
end
