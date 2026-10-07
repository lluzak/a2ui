module Tools
  # What the agent calls when someone submits the picker it drew.
  #
  # The point of the demo is the round trip: the surface collects the criteria,
  # the action carries them back, and the agent has somewhere real to take them.
  # The data is canned; a host would query its own inventory here.
  class FindRestaurants < RubyLLM::Tool
    description "Finds Lisbon restaurants matching a cuisine, budget and party size"
    param :cuisine, type: "string", desc: "e.g. seafood, portuguese, fine dining", required: false
    param :budget, type: "string", desc: "1 to 4, where 1 is cheapest", required: false
    param :party_size, type: "integer", desc: "How many people are eating", required: false

    TABLE = [
      { name: "Belcanto", cuisine: "fine dining", budget: 4, seats: 8,
        note: "Two Michelin stars, tasting menu by José Avillez" },
      { name: "Cervejaria Ramiro", cuisine: "seafood", budget: 2, seats: 12,
        note: "Garlic prawns and a queue that moves fast" },
      { name: "Prado", cuisine: "portuguese", budget: 3, seats: 6,
        note: "Seasonal farm-to-table in Baixa" },
      { name: "A Cevicheria", cuisine: "seafood", budget: 2, seats: 4,
        note: "Peruvian-Portuguese, no reservations, giant octopus overhead" },
      { name: "Time Out Market", cuisine: "casual", budget: 1, seats: 40,
        note: "Every Lisbon chef under one roof" }
    ].freeze

    def execute(cuisine: nil, budget: nil, party_size: nil)
      matches = TABLE
      matches = matches.select { |r| r[:cuisine] == cuisine.to_s.downcase } if cuisine.present?
      matches = matches.select { |r| r[:budget] <= budget.to_i } if budget.present?
      matches = matches.select { |r| r[:seats] >= party_size.to_i } if party_size.present?
      matches = TABLE.first(3) if matches.empty?

      { restaurants: matches }
    end
  end
end
