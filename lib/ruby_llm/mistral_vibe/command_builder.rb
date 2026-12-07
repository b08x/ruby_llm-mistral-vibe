# frozen_string_literal: true

module RubyLLM
  module MistralVibe
    # Builds `vibe` CLI command arguments, environment hashes, and exit error messages.
    module CommandBuilder
      LIMIT_FLAGS = {
        max_turns: "--max-turns",
        max_tokens: "--max-tokens",
        max_price: "--max-price",
        time_limit: "--time-limit"
      }.freeze

      EXIT_MESSAGES = {
        1 => "Mistral Vibe usage/config error (exit 1): %<detail>s. " \
             "Check ~/.vibe/config.toml model aliases or active_model.",
        2 => "Mistral Vibe infrastructure failure (exit 2): %<detail>s",
        4 => "Mistral Vibe aborted (exit 4): %<detail>s"
      }.freeze

      module_function

      def build request:, context:, options:
        command = base_command options[:cli_path], context
        append_optional_flags command, request, context[:system_prompt_path]
        append_tool_flags command, options
        append_limit_flags command, options
        command
      end

      def base_command cli_path, context
        [
          cli_path,
          "--prompt-file",
          context[:prompt_path],
          "--output",
          context[:output_format],
          "--output-dir",
          context[:output_dir]
        ]
      end

      def append_optional_flags command, request, system_prompt_path
        command.push "--system-prompt-file", system_prompt_path if system_prompt_path
        model_id = resolve_model_id request[:model]
        command.push "--model", model_id unless model_id.empty?
      end

      def resolve_model_id model_id
        value = model_id.to_s.strip
        value.empty? ? ENV.fetch("VIBE_MODEL", "").strip : value
      end

      def append_tool_flags command, options
        options[:enabled_tools].each { |pattern| command.push "--enabled-tools", pattern }
        options[:disabled_tools].each { |pattern| command.push "--disabled-tools", pattern }
      end

      def append_limit_flags command, options
        LIMIT_FLAGS.each do |key, flag|
          value = options[key]
          command.push flag, value.to_s unless value.nil?
        end
      end

      def environment options
        vibe_home = options[:vibe_home].to_s.strip
        vibe_home.empty? ? {} : {"VIBE_HOME" => File.expand_path(vibe_home)}
      end

      def format_exit_error code, detail, export
        return format_limit_error detail, export if code == 3

        template = EXIT_MESSAGES[code]
        return format template, detail: detail if template

        "Mistral Vibe exited with status #{code}: #{detail}"
      end

      def format_limit_error detail, export
        stop_reason = export["stop_reason"].to_s.strip
        reason_note = stop_reason.empty? ? "" : " [stop_reason=#{stop_reason}]"
        "Mistral Vibe limit or refusal stop (exit 3)#{reason_note}: #{detail}"
      end
    end
  end
end
