# frozen_string_literal: true

require "yaml"

# Upstream's language-neutral conformance suites, run against this port.
#
# Each case names an action; the runner below maps it onto our API and
# compares plain JSON values. An action with no runner yet is skipped.
RSpec.describe "A2UI conformance" do
  root = File.join(A2ui::Specification::ROOT, "conformance")

  suites = {
    "direct_json" => %w[agent/direct_json/response_parser.yaml agent/direct_json/compiler.yaml]
  }

  # Cases we do not meet yet, with the reason. They run as pending, so one
  # that starts passing fails until it comes off this list.
  backlog = {
    "unwrap raises on a reply with no block; upstream returns its text" => %w[
      test_unwrap_response_without_tags_is_one_text_part
      test_unwrap_empty_response_has_no_parts
      test_unwrap_close_tag_in_prose_stays_text
      test_parse_response_express_tags_remain_plain_text
      test_parse_response_without_tags_is_one_text_part
    ],
    "no recovery of a payload whose opening tag is missing" => %w[
      test_has_format_content_recovered_bare_payload
      test_has_format_content_recovered_fenced_payload
      test_unwrap_bare_payload_with_close_tag
      test_unwrap_close_tag_inside_string_without_open_tag
      test_unwrap_closed_fence_before_close_tag
      test_unwrap_fenced_open_with_close_tag
      test_unwrap_inline_backticks_in_prose_before_payload_with_close_tag
      test_unwrap_prose_before_bare_payload_with_close_tag
      test_unwrap_prose_with_punctuation_before_payload_with_close_tag
      test_unwrap_stray_close_tag_in_prose_then_recovered_payload
    ],
    "inline code backticks around a block are kept" => %w[
      test_unwrap_inline_code_around_block_stripped
      test_unwrap_inline_code_tags_stripped
    ],
    "an unclosed block raises instead of coming back not final" => %w[
      test_unwrap_unterminated_block_is_not_final
    ],
    "PayloadFixer does not repair raw newlines, backticks or typographic quotes as upstream does" => %w[
      test_compile_json_crlf_in_prose_handled_uniformly
      test_compile_json_inline_backticks_stripped
      test_compile_json_newline_in_cjk_text_kept
      test_compile_json_newline_in_component_and_envelope_identifiers_stripped
      test_compile_json_newline_in_create_surface_data_model_preserved
      test_compile_json_newline_in_data_model_value_preserved
      test_compile_json_newline_in_id_stripped
      test_compile_json_newline_in_key_stripped
      test_compile_json_newline_in_prose_kept
      test_compile_json_preserves_typographic_quotes_in_strings
    ],
    "a number beyond a double is not a ParseError" => %w[
      test_compile_json_number_out_of_range_is_a_parse_error
    ],
    "the validator does not check callRendererFunction against the catalog and surfaces" => %w[
      test_compile_json_call_renderer_function_catalog_not_held_is_a_validation_error
      test_compile_json_call_renderer_function_nested_call_extra_field_is_a_validation_error
      test_compile_json_call_renderer_function_nested_call_null_args_is_a_validation_error
      test_compile_json_call_renderer_function_nested_call_null_catalog_id_is_a_validation_error
      test_compile_json_call_renderer_function_nested_call_under_non_string_call_key_is_a_validation_error
      test_compile_json_call_renderer_function_nested_index_call_is_a_validation_error
      test_compile_json_call_renderer_function_non_string_path_is_a_validation_error
      test_compile_json_call_renderer_function_on_surface_created_later_is_a_validation_error
      test_compile_json_call_renderer_function_on_surface_deleted_earlier_is_a_validation_error
      test_compile_json_call_renderer_function_path_with_extra_field_is_a_validation_error
      test_compile_json_call_renderer_function_renderer_only_is_a_validation_error
      test_compile_json_call_renderer_function_unknown_directive_in_args_is_a_validation_error
      test_compile_json_call_renderer_function_unknown_function_is_a_validation_error
    ]
  }.flat_map { |reason, names| names.map { |name| [ name, reason ] } }.to_h

  # Upstream's error categories, as the classes of ours that satisfy them.
  categories = {
    "ParseError" => [ A2ui::ParseError ],
    "ValidationError" => [ A2ui::ValidationError ],
    "CatalogError" => [ A2ui::CatalogError ]
  }

  define_method(:conformance_root) { root }
  define_method(:categories) { categories }

  def load_catalog(spec)
    spec ||= "test_data/catalogs/simplified_catalog_v1_0.json"
    spec = spec["catalog"] if spec.is_a?(Hash) && spec.key?("catalog")
    path = spec.is_a?(String) ? spec : nil
    document = path ? JSON.parse(File.read(File.join(conformance_root, path))) : spec
    document = { "catalogId" => path }.merge(document) unless document.key?("catalogId")
    version = document.fetch("protocolVersion", "1.0")

    A2ui::CatalogConfig.from_schema(name: document["catalogId"], schema: document).build(version: version)
  end

  def parser_for(test)
    inference = A2ui::InferenceFormats.for(test.dig("args", "format") == "express" ? :express : :json)
    A2ui::Parser.new(load_catalog(test.dig("args", "catalog") || test.dig("args", "catalogs")&.first),
      inference: inference)
  end

  def run_action(test)
    parser = parser_for(test)
    args = test["args"] || {}

    case test["action"]
    when "compile"
      parser.compile(test["input"])
    when "unwrap"
      serialize_raw(parser.unwrap(test["input"]))
    when "has_format_content"
      parser.a2ui?(test["input"], complete: args.fetch("complete", false))
    when "parse_response"
      input = args.fetch("wrapped", true) ? test["input"] : wrap(parser, test["input"])
      serialize_parsed(parser.parse(input))
    else
      skip "No runner for #{test['action'].inspect} yet"
    end
  end

  # Upstream gives text and blocks a part each; ours carry a block with the
  # text before it.
  def serialize_raw(parts)
    parts.flat_map do |part|
      out = []
      out << { "text" => part.text } if part.text?
      if part.raw
        raw = { "a2ui_raw" => part.raw }
        raw["is_final"] = false unless part.final?
        out << raw
      end
      out
    end
  end

  def serialize_parsed(parts)
    parts.flat_map do |part|
      out = []
      out << { "text" => part.text } if part.text?
      out << { "a2ui" => part.messages } if part.messages
      out
    end
  end

  def wrap(parser, raw)
    "#{parser.inference.open_tag}#{raw}#{parser.inference.close_tag}"
  end

  def error_category(error)
    error = error.cause if error.is_a?(A2ui::CompilationError) && error.cause
    categories.find { |_, classes| classes.any? { |klass| error.is_a?(klass) } }&.first || error.class.name
  end

  suites.each do |format, files|
    describe format do
      files.each do |file|
        describe file do
          YAML.load_file(File.join(root, file)).each do |test|
            it test["name"] do
              pending backlog[test["name"]] if backlog.key?(test["name"])

              if (expected = test["expect_error"])
                expect { run_action(test) }.to raise_error(A2ui::Error) { |error|
                  expect(error_category(error)).to eq(expected["category"])
                  expect(error.message).to match(Regexp.new(expected["message"])) if expected["message"]
                }
              else
                expect(run_action(test)).to eq(test["expect"])
              end
            end
          end
        end
      end
    end
  end
end
