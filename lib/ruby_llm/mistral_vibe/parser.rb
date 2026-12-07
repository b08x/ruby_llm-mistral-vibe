# frozen_string_literal: true

require "json"

module RubyLLM
  module MistralVibe
    # Parses Vibe headless history entries and export.json into RubyLLM objects.
    module Parser
      module_function

      def parse_json_history stdout
        entries = JSON.parse stdout
        unless entries.is_a? Array
          fail RubyLLM::Providers::MistralVibe::Error, "Mistral Vibe --output json must be an array"
        end

        filter_committed entries
      rescue JSON::ParserError => error
        raise RubyLLM::Providers::MistralVibe::Error,
              "Mistral Vibe emitted invalid JSON: #{error.message}"
      end

      def parse_ndjson_line line
        JSON.parse line
      rescue JSON::ParserError => error
        raise RubyLLM::Providers::MistralVibe::Error,
              "Mistral Vibe emitted invalid NDJSON: #{error.message}: #{line.inspect}"
      end

      def filter_committed entries
        entries.reject { |entry| discarded? entry }
      end

      def discarded? entry
        entry.dig("outcome", "type") == "discarded"
      end

      def extract_assistant_text entries
        assistant = entries.rfind do |entry|
          !discarded?(entry) && entry["type"] == "message" && entry["role"] == "assistant"
        end
        return unless assistant

        extract_message_text assistant
      end

      def extract_message_text entry
        blocks = Array entry["content"]
        blocks.filter_map { |block| block["text"] if block.is_a? Hash }
              .join
      end

      def extract_effects entries
        entries.filter_map do |entry|
          next unless entry["type"] == "effect" && !discarded?(entry)

          detail = entry["detail"].is_a?(Hash) ? entry["detail"] : {}
          {
            id: entry["id"],
            toolName: detail["toolName"] || entry["toolName"],
            input: detail["input"] || entry["input"],
            state: entry["state"]
          }
        end
      end

      def read_export output_dir
        path = File.join output_dir, "export.json"
        return {} unless File.exist? path

        JSON.parse File.read(path)
      rescue JSON::ParserError
        {}
      end

      def build_tokens export
        usage = export["usage"].is_a?(Hash) ? export["usage"] : {}
        RubyLLM::Tokens.new(
          input: integer_or_nil(usage["input_tokens"]),
          output: integer_or_nil(usage["output_tokens"]),
          cache_read: integer_or_nil(usage["cached_input_tokens"]),
          reported_cost: float_or_nil(export["cost_usd"])
        )
      end

      def build_message content:, model:, metadata:
        export = metadata[:export]
        RubyLLM::Message.new(
          role: :assistant,
          content: content,
          model: model,
          tokens: build_tokens(export),
          finish_reason: resolve_finish_reason(export),
          tool_calls: nil,
          raw: build_raw_payload(metadata)
        )
      end

      def resolve_finish_reason export
        stop_reason = export["stop_reason"].to_s.strip
        stop_reason.empty? ? :stop : stop_reason.to_sym
      end

      def build_raw_payload metadata
        events = metadata[:events]
        stderr = metadata[:stderr].to_s
        {
          events: events,
          effects: extract_effects(events),
          export: metadata[:export],
          stderr: stderr.empty? ? nil : stderr
        }
      end

      def integer_or_nil value
        value.nil? ? nil : value.to_i
      end

      def float_or_nil value
        value.nil? ? nil : value.to_f
      end
    end
  end
end
