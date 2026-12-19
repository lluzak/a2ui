require "a2ui"

RSpec.describe A2ui::ClientEvent::Parser do
  subject(:parser) { described_class.new(version: version) }

  let(:version) { "0.9.1" }

  let(:action_payload) do
    {
      "version" => "v0.9.1",
      "action" => {
        "name" => "submit_booking",
        "surfaceId" => "s1",
        "sourceComponentId" => "book_button",
        "timestamp" => "2026-08-18T10:00:00Z",
        "context" => { "guests" => 2 }
      }
    }
  end

  describe "#parse" do
    it "returns an action with its fields read out" do
      event = parser.parse(action_payload)

      expect(event).to be_action
      expect(event.name).to eq("submit_booking")
      expect(event.surface_id).to eq("s1")
      expect(event.source_component_id).to eq("book_button")
      expect(event.context).to eq({ "guests" => 2 })
    end

    it "accepts a JSON string" do
      expect(parser.parse(JSON.generate(action_payload)).name).to eq("submit_booking")
    end

    it "returns an error event" do
      payload = {
        "version" => "v0.9.1",
        "error" => { "code" => "VALIDATION_FAILED", "surfaceId" => "s1",
                     "path" => "/components/0/text", "message" => "text is required" }
      }

      event = parser.parse(payload)

      expect(event).to be_error
      expect(event).to be_validation_failure
      expect(event.path).to eq("/components/0/text")
    end

    it "rejects an action that is missing required fields" do
      payload = { "version" => "v0.9.1", "action" => { "name" => "submit" } }

      expect { parser.parse(payload) }
        .to raise_error(A2ui::ValidationError, /Invalid renderer-to-agent event/)
    end

    it "rejects an event naming no known type" do
      expect { parser.parse({ "version" => "v0.9.1", "something" => {} }, validate: false) }
        .to raise_error(A2ui::ParseError, /Unrecognised renderer-to-agent event/)
    end

    it "rejects input that is not JSON" do
      expect { parser.parse("not json") }.to raise_error(A2ui::ParseError, /Failed to parse/)
    end

    it "rejects input that is neither a Hash nor a String" do
      expect { parser.parse([ 1, 2 ]) }
        .to raise_error(A2ui::ParseError, /must be a Hash or JSON string/)
    end

    it "can skip validation" do
      payload = { "version" => "v0.9.1", "action" => { "name" => "submit" } }

      expect(parser.parse(payload, validate: false).name).to eq("submit")
    end
  end

  describe "the events it returns" do
    it "reports which kind each event is" do
      action = parser.parse(action_payload)
      error = parser.parse({
        "version" => "v0.9.1",
        "error" => { "code" => "RENDER_FAILED", "surfaceId" => "s1", "message" => "boom" }
      })

      expect([ action.action?, action.error? ]).to eq([ true, false ])
      expect([ error.action?, error.error? ]).to eq([ false, true ])
      expect(error).not_to be_validation_failure
    end

    it "describes a generic error without inventing a path" do
      error = parser.parse({
        "version" => "v0.9.1",
        "error" => { "code" => "RENDER_FAILED", "surfaceId" => "s1", "message" => "boom" }
      })

      expect(error.to_prompt).to eq('The renderer reported RENDER_FAILED on surface "s1": boom')
    end
  end

  describe "#parse_all" do
    it "parses a batch of events" do
      expect(parser.parse_all([ action_payload, action_payload ]).map(&:name))
        .to eq(%w[submit_booking submit_booking])
    end
  end

  describe "Action#to_prompt" do
    it "describes the interaction for feeding back to the model" do
      expect(parser.parse(action_payload).to_prompt)
        .to eq('The user triggered "submit_booking" on component "book_button" of surface "s1" with {"guests":2}.')
    end
  end

  context "with the v1.0 specification" do
    let(:version) { "1.0" }

    it "prefers the human-readable message v1.0 actions can carry" do
      payload = {
        "version" => "1.0",
        "action" => {
          "name" => "submit_booking",
          "userMessage" => "booked a table for two",
          "surfaceId" => "s1",
          "sourceComponentId" => "book_button",
          "timestamp" => "2026-08-18T10:00:00Z",
          "context" => {}
        }
      }

      expect(parser.parse(payload).to_prompt)
        .to eq('The user booked a table for two on component "book_button" of surface "s1".')
    end

    it "describes a function call for feeding back to the model" do
      payload = {
        "version" => "1.0",
        "callAgentFunction" => {
          "surfaceId" => "s1",
          "functionCallId" => "call-1",
          "callFunction" => { "@call" => "search", "args" => { "query" => "lisbon" } }
        }
      }

      event = parser.parse(payload)

      expect(event.to_prompt).to eq('The renderer asked the agent to run "search" with {"query":"lisbon"}.')
      expect([ event.action?, event.error? ]).to eq([ false, false ])
    end

    it "reads the renderer's answer to a function the agent called" do
      event = parser.parse({ "version" => "1.0",
                             "rendererFunctionResponse" => { "functionCallId" => "c1", "value" => [ 1920, 1080 ] } })

      expect(event.to_prompt).to eq('The renderer answered function call "c1" with [1920,1080].')
      expect(event.error?).to be(false)
    end

    it "reads a refused function call as an error" do
      event = parser.parse({ "version" => "1.0", "rendererFunctionResponse" => {
        "functionCallId" => "c1", "error" => { "code" => "INVALID_FUNCTION_CALL", "message" => "Not allowed." }
      } })

      expect(event.to_prompt).to eq('The renderer refused function call "c1" with INVALID_FUNCTION_CALL: Not allowed.')
      expect(event.error?).to be(true)
    end

    it "reads a request for the agent to run a function" do
      payload = {
        "version" => "1.0",
        "callAgentFunction" => {
          "surfaceId" => "s1",
          "functionCallId" => "call-1",
          "callFunction" => { "@call" => "search", "args" => { "query" => "lisbon" } }
        }
      }

      event = parser.parse(payload)

      expect(event.name).to eq("search")
      expect(event.function_call_id).to eq("call-1")
      expect(event.arguments).to eq({ "query" => "lisbon" })
    end
  end

  describe ".validation_failed" do
    let(:detail) do
      A2ui::ErrorDetail.new("0.updateComponents.components.0.min", "invalid_value",
        "does not match format: date")
    end
    let(:error) { A2ui::ValidationError.new("A2UI validation failed: bad date", details: [ detail ]) }

    it "builds an error the protocol accepts" do
      event = A2ui::ClientEvent.validation_failed(error, surface_id: "s1")

      expect(described_class.new.parse(event)).to be_validation_failure
    end

    it "points at the field that failed, as a pointer into the message" do
      event = A2ui::ClientEvent.validation_failed(error, surface_id: "s1")

      expect(event["error"]["path"]).to eq("/components/0/min")
      expect(event["error"]["surfaceId"]).to eq("s1")
    end

    it "names the field in the sentence the agent is told" do
      event = A2ui::ClientEvent.validation_failed(error, surface_id: "s1")

      expect(A2ui::ClientEvent::Error.new(event).to_prompt)
        .to include("VALIDATION_FAILED at /components/0/min", "bad date")
    end

    it "falls back to the root when the failure has no path" do
      bare = A2ui::ValidationError.new("A2UI validation failed")

      expect(A2ui::ClientEvent.validation_failed(bare, surface_id: "s1")["error"]["path"]).to eq("/")
    end

    it "takes a payload that failed to compile, which names no field" do
      event = A2ui::ClientEvent.validation_failed(A2ui::CompilationError.new("bad argument", raw_content: ""), surface_id: "s1")

      expect(event["error"]).to include("path" => "/", "message" => "bad argument")
    end
  end
end
