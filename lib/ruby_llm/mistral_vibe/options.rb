# frozen_string_literal: true

module RubyLLM
  module MistralVibe
    # Resolves and validates per-request and global configuration options for Mistral Vibe.
    module Options
      ALLOWED_KEYS = %i[
        enabled_tools
        disabled_tools
        max_turns
        max_tokens
        max_price
        time_limit
        working_directory
        cli_path
        vibe_home
        timeout
      ].freeze

      LIMIT_KEYS = %i[max_turns max_tokens max_price time_limit].freeze
      DEFAULT_TIMEOUT = 300

      module_function

      def resolve provider_options, config
        raw = extract_raw_options provider_options
        merged = base_options(raw, config).merge limit_options(raw, config)
        merged.merge tool_options(raw)
      end

      def base_options raw, config
        {
          cli_path: raw[:cli_path] || config.mistral_vibe_cli_path || ENV.fetch("VIBE_BIN", "vibe"),
          working_directory: raw[:working_directory] || config.mistral_vibe_working_directory,
          timeout: resolve_timeout(raw, config),
          vibe_home: raw[:vibe_home] || config.mistral_vibe_vibe_home
        }
      end

      def limit_options raw, config
        LIMIT_KEYS.to_h do |key|
          [key, pick(raw, key, config.public_send("mistral_vibe_#{key}"))]
        end
      end

      def tool_options raw
        {
          enabled_tools: normalize_tool_list(raw[:enabled_tools]),
          disabled_tools: normalize_tool_list(raw[:disabled_tools])
        }
      end

      def extract_raw_options provider_options
        validate_top_level_options! provider_options
        raw = provider_options[:mistral_vibe] || provider_options["mistral_vibe"] || {}
        validate_mistral_vibe_keys! raw
      end

      def validate_top_level_options! provider_options
        unless provider_options.is_a? Hash
          fail ArgumentError, "RubyLLM provider_options must be a Hash"
        end

        unsupported_top = provider_options.keys.reject { |key| key.to_s == "mistral_vibe" }
        return if unsupported_top.empty?

        details = unsupported_top.map(&:inspect).join(", ")
        fail RubyLLM::Providers::MistralVibe::UnsupportedFeatureError,
             "Unsupported provider_options for Mistral Vibe: #{details}"
      end

      def validate_mistral_vibe_keys! raw
        fail ArgumentError, "Mistral Vibe provider_options must be a Hash" unless raw.is_a? Hash

        symbolized = raw.transform_keys(&:to_sym)
        unknown = symbolized.keys - ALLOWED_KEYS
        return symbolized if unknown.empty?

        details = unknown.map(&:inspect).join(", ")
        fail RubyLLM::Providers::MistralVibe::UnsupportedFeatureError,
             "Unknown Mistral Vibe provider_options: #{details}"
      end

      def resolve_timeout raw, config
        value = raw.key?(:timeout) ? raw[:timeout] : config.mistral_vibe_timeout
        value = DEFAULT_TIMEOUT if value.nil?
        timeout = Float value
        unless timeout.finite? && timeout.positive?
          fail ArgumentError, "Mistral Vibe timeout must be greater than zero"
        end

        timeout
      rescue TypeError, ArgumentError
        raise ArgumentError, "Mistral Vibe timeout must be a positive number"
      end

      def pick raw, key, configured
        raw.key?(key) ? raw[key] : configured
      end

      def normalize_tool_list value
        Array(value).map(&:to_s).reject(&:empty?)
      end
    end
  end
end
