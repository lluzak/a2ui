# frozen_string_literal: true

RSpec.describe A2ui::IntegrityChecker do
  let(:catalog) { A2ui::CatalogConfig.bundled(version: "0.9.1").build(version: "0.9.1") }
  let(:fields_map) { A2ui::ComponentReferences.extract_fields(catalog) }

  def component(id, type = "Text", **rest)
    { "id" => id, "component" => type, **rest }
  end

  def check(*groups, **options)
    described_class.check_components!(groups, fields_map, **options)
  end

  describe ".check_components!" do
    it "accepts a tree whose references all resolve" do
      expect { check([ component("root", "Column", "children" => [ "line" ]), component("line") ]) }
        .not_to raise_error
    end

    it "rejects two components sharing an id" do
      expect { check([ component("root", "Column", "children" => [ "line" ]), component("line"), component("line") ]) }
        .to raise_error(A2ui::IntegrityError, /Duplicate component ID: line/)
    end

    it "allows a later message to redefine a component an earlier one sent" do
      first = [ component("root", "Column", "children" => [ "line" ]), component("line") ]
      second = [ component("line", "Text", "text" => "replaced") ]

      expect { check(first, second) }.not_to raise_error
    end

    it "rejects a reference to a component nothing defines" do
      expect { check([ component("root", "Column", "children" => [ "ghost" ]) ]) }
        .to raise_error(A2ui::IntegrityError, /ghost/)
    end

    it "rejects a payload with nothing to start drawing from" do
      expect { check([ component("line") ]) }
        .to raise_error(A2ui::IntegrityError, /no component has id="root"/i)
    end

    it "accepts a missing root when the renderer already holds one" do
      expect { check([ component("line") ], allow_missing_root: true) }.not_to raise_error
    end

    it "accepts dangling references when the renderer already holds the components" do
      expect { check([ component("root", "Column", "children" => [ "ghost" ]) ], allow_dangling_references: true) }
        .not_to raise_error
    end
  end

  # v1.0 lets createSurface carry components; v0.9.1 does not.
  describe "a v1.0 payload whose root is declared in createSurface" do
    let(:v1_catalog) { A2ui::CatalogConfig.bundled(version: "1.0").build(version: "1.0") }

    it "is accepted, with the children defined by a later message" do
      payload = [
        { "version" => "v1.0", "createSurface" => {
          "surfaceId" => "s", "catalogId" => v1_catalog.catalog_id,
          "components" => [ { "id" => "root", "component" => "Column", "children" => [ "line" ] } ] } },
        { "version" => "v1.0", "updateComponents" => { "surfaceId" => "s",
          "components" => [ { "id" => "line", "component" => "Text", "text" => "hi" } ] } }
      ]

      expect { A2ui::Validator.new(v1_catalog).validate!(payload) }.not_to raise_error
    end
  end

  describe ".check_recursion_and_paths!" do
    it "accepts a JSON pointer, with or without its leading slash" do
      expect { described_class.check_recursion_and_paths!({ "path" => "/user/name" }) }.not_to raise_error
      expect { described_class.check_recursion_and_paths!({ "path" => "user/name" }) }.not_to raise_error
    end

    it "rejects a path that is not a pointer" do
      expect { described_class.check_recursion_and_paths!({ "path" => "user..name~2" }) }
        .to raise_error(A2ui::ValidationError, /Invalid path syntax/)
    end

    it "refuses to descend past the global depth limit" do
      deep = (0..A2ui::Constants::MAX_GLOBAL_DEPTH + 1).reduce({ "text" => "bottom" }) { |node, _| { "child" => node } }

      expect { described_class.check_recursion_and_paths!(deep) }
        .to raise_error(A2ui::RecursionError, /Global recursion limit/)
    end

    it "refuses function calls nested past their own, tighter limit" do
      deep = (0..A2ui::Constants::MAX_FUNCTION_CALL_DEPTH + 1)
        .reduce({ "call" => "required", "args" => {} }) { |node, _| { "call" => "not", "args" => { "value" => node } } }

      expect { described_class.check_recursion_and_paths!(deep) }
        .to raise_error(A2ui::RecursionError, /function call depth/)
    end
  end
end
