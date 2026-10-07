module Tools
  # Books one of them. Canned, but it returns a reference the agent can show
  # back on the surface, which is the half of the loop a form usually wants.
  class BookTable < RubyLLM::Tool
    description "Books a table at a Lisbon restaurant"
    param :restaurant, type: "string", desc: "The restaurant to book", required: true
    param :when_iso, type: "string", desc: "RFC 3339 date-time, e.g. 2026-08-29T20:00:00Z", required: true
    param :party_size, type: "integer", desc: "How many people", required: true

    def execute(restaurant:, when_iso:, party_size:)
      return { status: "error", message: "#{restaurant} has nothing that evening." } if party_size.to_i > 8

      { status: "confirmed", reference: "LIS-#{SecureRandom.hex(3).upcase}",
        restaurant: restaurant, at: when_iso, party_size: party_size }
    end
  end
end
