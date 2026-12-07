# frozen_string_literal: true

require "tempfile"
require "tmpdir"

module RubyLLM
  module MistralVibe
    # Executes headless `vibe` runs and finalizes RubyLLM responses.
    module Execution
      module_function

      def run request, context:, &stream
        with_prompt_files request[:prompt], request[:system_prompt] do |prompt_path, sys_path|
          Dir.mktmpdir "ruby-llm-mistral-vibe-out-" do |output_dir|
            paths = {prompt_path: prompt_path, system_prompt_path: sys_path, output_dir: output_dir}
            execute_in_dir paths, context, request, &stream
          end
        end
      end

      def execute_in_dir paths, context, request, &stream
        cmd_ctx = paths.merge output_format: (stream ? "streaming" : "json")
        command = build_command context, request, cmd_ctx
        dispatch command, context.merge(output_dir: paths[:output_dir]), request, &stream
      end

      def build_command context, request, paths
        context[:runner].build_command(
          request: request, context: paths, options: context[:options]
        )
      end

      def dispatch command, context, request, &stream
        if stream
          run_streaming command, context: context, request: request, &stream
        else
          run_non_streaming command, context: context, request: request
        end
      end

      def with_prompt_files prompt, system_prompt
        Tempfile.create ["ruby-llm-mistral-vibe-prompt-", ".txt"] do |prompt_file|
          write_temp_file prompt_file, prompt
          next yield prompt_file.path, nil unless system_prompt

          Tempfile.create ["ruby-llm-mistral-vibe-system-", ".txt"] do |sys_file|
            write_temp_file sys_file, system_prompt
            yield prompt_file.path, sys_file.path
          end
        end
      end

      def write_temp_file file, content
        file.write content
        file.close
      end

      def run_non_streaming command, context:, request:
        stdout, stderr, status = context[:runner].capture(
          command, working_directory: context[:working_directory], options: context[:options]
        )
        export = check_export! context, status, stderr
        events = Parser.parse_json_history stdout
        finalize_response({events: events, export: export, stderr: stderr}, request: request)
      end

      def run_streaming command, context:, request:, &stream
        state = {events: [], model_id: request[:model]}
        stderr, status, yielded = read_stream command, context, state, &stream
        export = check_export! context, status, stderr
        if yielded.zero?
          fail RubyLLM::Providers::MistralVibe::Error,
               "Mistral Vibe streaming completed without yielding any events"
        else
          result = {events: state[:events], export: export, stderr: stderr}
          finalize_response result, request: request
        end
      end

      def read_stream command, context, state, &stream
        yielded = 0
        stderr, status = context[:runner].stream_lines(
          command, working_directory: context[:working_directory], options: context[:options]
        ) { |line| yielded += process_stream_line(line, state[:events], state[:model_id], &stream) }
        [stderr, status, yielded]
      end

      def check_export! context, status, stderr
        export = Parser.read_export context[:output_dir]
        return export if status.success?

        context[:runner].raise_invocation_error! status, stderr: stderr, export: export
      end

      def process_stream_line line, events, model_id
        return 0 if line.strip.empty?

        entry = Parser.parse_ndjson_line line
        return 0 if Parser.discarded? entry

        events << entry
        return 0 unless entry["type"] == "message" && entry["role"] == "assistant"

        chunk_text = Parser.extract_message_text entry
        yield RubyLLM::Chunk.new(role: :assistant, content: chunk_text, model: model_id)
        1
      end

      def finalize_response result, request:
        content = Parser.extract_assistant_text result[:events]
        if content.to_s.strip.empty?
          fail RubyLLM::Providers::MistralVibe::Error,
               "Mistral Vibe completed without a final response"
        else
          validated = validate_content content, request[:schema]
          Parser.build_message content: validated, model: request[:model], metadata: result
        end
      end

      def validate_content content, schema
        schema ? StructuredOutput.extract_and_validate!(content, schema) : content
      end
    end
  end
end
