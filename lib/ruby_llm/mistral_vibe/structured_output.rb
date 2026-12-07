# frozen_string_literal: true

require "json"
require "json_schemer"

module RubyLLM
  module MistralVibe
    # Embeds JSON schemas into prompts and validates extracted JSON responses.
    module StructuredOutput
      FENCE_PATTERN = /\A```(?:json)?\s*\n?(.*?)\n?```\s*\z/m

      module_function

      def embed_schema prompt, schema
        definition = schema_definition schema
        <<~PROMPT
          #{prompt}

          Respond with only valid JSON matching this schema:
          #{JSON.pretty_generate definition}
        PROMPT
      end

      def extract_and_validate! text, schema
        stripped = strip_fences text.to_s
        parsed = parse_json! stripped
        validate_schema! parsed, schema_definition(schema)
        stripped
      end

      def schema_definition schema
        raw = schema[:schema] || schema["schema"] || schema
        JSON.parse JSON.generate(raw)
      end

      def strip_fences text
        trimmed = text.strip
        match = FENCE_PATTERN.match trimmed
        match ? match[1].strip : trimmed
      end

      def parse_json! text
        JSON.parse text
      rescue JSON::ParserError => error
        raise RubyLLM::Providers::MistralVibe::Error,
              "Mistral Vibe returned invalid JSON for schema: #{error.message}"
      end

      def validate_schema! parsed, definition
        errors = JSONSchemer.schema(definition).validate(parsed).to_a
        return if errors.empty?

        formatted = errors.map { |err| format_validation_error err }
        details = formatted.join "; "
        fail RubyLLM::Providers::MistralVibe::Error,
             "Mistral Vibe JSON failed schema validation: #{details}"
      end

      def format_validation_error err
        pointer = err["data_pointer"].to_s
        pointer = "/" if pointer.empty?
        "#{pointer}: #{err["error"] || err["type"]}"
      end
    end
  end
end
