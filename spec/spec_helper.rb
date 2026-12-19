# frozen_string_literal: true

# Catalogs are read off disk, so specs write them somewhere temporary.
require "tmpdir"
require "a2ui"

# A second v1.0 catalog (Chart, Gauge, percent), whose names the basic
# catalog does not define.
module CatalogHelpers
  def charts_catalog
    path = File.join(A2ui::Specification::ROOT, "conformance/test_data/catalogs/custom_catalog_v1_0.json")
    A2ui::CatalogConfig.from_schema(name: "charts", schema: JSON.parse(File.read(path))).build(version: "1.0")
  end
end

RSpec.configure do |config|
  config.include CatalogHelpers
  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end

  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end

  config.disable_monkey_patching!
  config.order = :random
  Kernel.srand config.seed
end
