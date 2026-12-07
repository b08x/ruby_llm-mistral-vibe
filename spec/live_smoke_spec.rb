# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Mistral Vibe live smoke", :live, type: :feature do
  let(:model) { ENV.fetch "VIBE_MODEL", "mistral-small" }

  describe "non-streaming ask" do
    let :response do
      RubyLLM.chat(model: model, provider: :mistral_vibe).ask "Reply with exactly: pong"
    end

    it "returns a RubyLLM::Message" do
      expect(response).to be_a(RubyLLM::Message)
    end

    it "returns non-empty content" do
      expect(response.content.strip).not_to be_empty
    end

    it "records positive output tokens" do
      expect(response.tokens.output).to be > 0
    end
  end

  describe "streaming ask" do
    it "yields chunks whose joined content matches the final response" do
      chunks = []
      response = RubyLLM.chat(model: model, provider: :mistral_vibe)
                        .ask("Reply with exactly: pong") do |chunk|
        chunks << chunk
      end

      expect(chunks.map(&:content).join).to eq(response.content)
    end
  end

  describe "structured output ask" do
    it "parses JSON matching the schema" do
      schema = {
        type: "object",
        required: ["pong"],
        properties: {pong: {type: "boolean"}},
        additionalProperties: false
      }
      response = RubyLLM.chat(model: model, provider: :mistral_vibe)
                        .with_schema(schema)
                        .ask("Return JSON with pong set to true.")

      expect(response.parsed).to eq({"pong" => true})
    end
  end
end
