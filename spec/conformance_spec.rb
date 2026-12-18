# frozen_string_literal: true

require "yaml"

# Upstream's language-neutral conformance suites, run against this port.
#
# Each case names an action; the runner below maps it onto our API and
# compares plain JSON values. An action with no runner yet is skipped.
RSpec.describe "A2UI conformance" do
  root = File.join(A2ui::Specification::ROOT, "conformance")

  suites = {
    "direct_json" => %w[agent/direct_json/response_parser.yaml agent/direct_json/compiler.yaml],
    "express" => %w[agent/express/response_parser.yaml agent/express/compiler.yaml agent/express/decompiler.yaml
      agent/express/prompt_generator.yaml agent/express/response_streaming.yaml]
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
      test_unwrap_express_response_without_tags_is_one_text_part
      test_unwrap_express_empty_response_has_no_parts
      test_unwrap_express_close_tag_in_prose_stays_text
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
      test_has_format_content_express_recovered_bare_payload
      test_has_format_content_express_recovered_fenced_payload
      test_unwrap_express_bare_payload_with_close_tag
      test_unwrap_express_close_tag_inside_string_without_open_tag
      test_unwrap_express_closed_fence_before_close_tag
      test_unwrap_express_fenced_open_with_close_tag
      test_unwrap_express_inline_backticks_in_prose_before_payload_with_close_tag
      test_unwrap_express_prose_before_bare_payload_with_close_tag
      test_unwrap_express_prose_with_punctuation_before_payload_with_close_tag
      test_unwrap_express_stray_close_tag_in_prose_then_recovered_payload
    ],
    "inline code backticks around a block are kept" => %w[
      test_unwrap_inline_code_around_block_stripped
      test_unwrap_inline_code_tags_stripped
      test_unwrap_express_inline_code_around_block_stripped
      test_unwrap_express_inline_code_tags_stripped
    ],
    "an unclosed block raises instead of coming back not final" => %w[
      test_unwrap_unterminated_block_is_not_final
      test_unwrap_express_unclosed_block_comment_leaves_the_block_unclosed
      test_unwrap_express_unterminated_block_is_not_final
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
      test_compile_express_standalone_call_renderer_only_function_is_validation_error
      test_compile_express_standalone_call_user_activation_function_is_validation_error
    ],
    "the validator does not reject a binding inside a static object" => %w[
      test_compile_express_map_with_call_like_keys_still_rejects_bindings
    ],
    "Express is v1.0 only" => %w[
      test_compile_express_event_user_message_before_v1_is_a_validation_error
      test_compile_express_index_system_function_before_v1_0_is_a_validation_error
      test_compile_express_unreferenced_variable_holding_a_system_function_before_v1_0_is_a_validation_error
      test_decompile_express_non_identifier_id_before_v1_0_derives_a_variable
      test_express_snippet_omits_event_user_message_before_v1_0
      test_express_snippet_omits_system_functions_before_v1_0
    ],
    "Express works with exactly one catalog" => %w[
      test_compile_express_index_system_function_with_several_catalogs_names_no_catalog
      test_compile_express_surface_targeting_names_a_catalog
      test_decompile_express_custom_metadata_and_catalog_id_properties_beside_mixins
      test_decompile_express_index_system_function_with_several_catalogs
      test_decompile_express_legacy_bare_catalog_id_on_v1_0
      test_decompile_express_two_surfaces_in_two_catalogs
      test_express_no_active_catalogs_is_an_error
      test_express_snippet_is_deterministic
      test_express_snippet_names_both_catalogs_and_their_ids
      test_express_snippet_names_only_agent_callable_functions_for_standalone_calls
      test_express_snippet_preserves_supplied_example_order
      test_express_snippet_renders_multi_catalog_examples
      test_express_snippet_with_two_catalogs_and_pruning
    ],
    "a catalog prunes components, not functions" => %w[
      test_express_snippet_omits_a_pruned_function
    ],
    "the Express rules do not narrow to an allowlist of messages" => %w[
      test_express_snippet_describes_data_statements_when_only_data_is_allowed
      test_express_snippet_describes_only_deletion_when_only_deletion_is_allowed
      test_express_snippet_describes_only_the_allowed_envelopes
    ],
    "compile takes a block's contents; unwrap strips the tags" => %w[
      test_compile_express_sentinel_tags_inside_strings_and_comments_preserved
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

  def load_catalog(spec, examples_glob: nil)
    spec ||= "test_data/catalogs/simplified_catalog_v1_0.json"
    spec = spec["catalog"] if spec.is_a?(Hash) && spec.key?("catalog")
    path = spec.is_a?(String) ? spec : nil
    document = path ? JSON.parse(File.read(File.join(conformance_root, path))) : spec
    document = { "catalogId" => path }.merge(document) unless document.key?("catalogId")
    # Our validator reads the unions from `$defs/anyComponent` and
    # `$defs/anyFunction`, which a few fixtures leave out.
    document = document.merge("$defs" => unions(document)) unless document["$defs"]
    version = document.fetch("protocolVersion", "1.0")

    A2ui::CatalogConfig.from_schema(name: document["catalogId"], schema: document, examples_glob: examples_glob)
      .build(version: version)
  end

  def unions(document)
    union = lambda do |section, discriminator|
      refs = document.fetch(section, {}).keys.map { |name| { "$ref" => "#/#{section}/#{name}" } }
      refs.empty? ? { "not" => {} } : { "oneOf" => refs, "discriminator" => { "propertyName" => discriminator } }
    end
    { "anyComponent" => union.call("components", "component"), "anyFunction" => union.call("functions", "@call") }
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
    when "generate_prompt_snippet"
      snippet(test)
    when "decompile"
      parser.inference.decompile(test["messages"], catalog: parser.catalog)
    when "has_format_content"
      parser.a2ui?(test["input"], complete: args.fetch("complete", false))
    when "parse_response"
      input = args.fetch("wrapped", true) ? test["input"] : wrap(parser, test["input"])
      serialize_parsed(parser.parse(input))
    else
      skip "No runner for #{test['action'].inspect} yet"
    end
  end

  def stream_parts(parts)
    parts.map do |part|
      next { "error" => { "category" => error_category(part.error) } } if part.error
      next { "a2ui" => part.messages } if part.messages

      { "text" => part.text }
    end
  end

  # Feeds each step's chunk and checks what it returned, then closes.
  def run_stream(test)
    args = test["args"]
    parser = parser_for(test)
    stream = A2ui::Express::StreamParser.new(parser.catalog, progressive_keys: args.fetch("progressive_keys", [ "text" ]),
      after_rejected_block: args["after_rejected_block"] == "continue" ? :continue : :end)
    streamed = []
    test["steps"].each do |step|
      if (expected = step["expect_error"])
        expect { stream.process_chunk(step["input"]) }.to raise_error(A2ui::Error) { |error|
          expect(error_category(error)).to eq(expected["category"])
          expect(stream_parts(error.partial_results)).to eq(step["expect_partial_results"]) if step["expect_partial_results"]
        }
        expect(stream.in_block?).to eq(step["expect_in_block"]) if step.key?("expect_in_block")
        return
      end

      parts = stream.process_chunk(step["input"])
      streamed.concat(parts)
      expect(stream_parts(parts)).to eq(step["expect"])
      expect(stream.in_block?).to eq(step["expect_in_block"]) if step.key?("expect_in_block")
    end

    if (expected = test["expect_error"])
      expect { stream.finish }.to raise_error(A2ui::Error) { |error| expect(error_category(error)).to eq(expected["category"]) }
      return
    end
    closing = stream.finish
    expect(stream_parts(closing)).to eq(test["expect_close"]) if test.key?("expect_close")
    return unless test["expect_matches_single_shot"]

    whole = parser.parse(test["steps"].map { |step| step["input"] }.join)
    expect(stream_parts(streamed + closing).filter_map { |part| part["a2ui"] }.flatten(1))
      .to eq(whole.filter_map(&:messages).flatten(1))
  end

  # Our prompt is written for one catalog, pruned to the components a case
  # keeps, with the examples it names.
  def snippet(test)
    spec = test.dig("args", "catalogs").first
    examples = test.dig("args", "examples")
    catalog = load_catalog(spec, examples_glob: examples && File.join(conformance_root, examples.first))
    spec.fetch("transformers", []).each do |transformer|
      catalog = catalog.with_pruning(components: transformer["component_pruning"]) if transformer["component_pruning"]
    end
    A2ui::PromptGenerator.new(catalog, inference: A2ui::InferenceFormats.for(:express))
      .generate(role: "", include_examples: !examples.nil?)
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

              if test["action"] == "parse_chunk"
                run_stream(test)
              elsif (expected = test["expect_error"])
                expect { run_action(test) }.to raise_error(A2ui::Error) { |error|
                  expect(error_category(error)).to eq(expected["category"])
                  expect(error.message).to match(Regexp.new(expected["message"])) if expected["message"]
                }
              elsif test["action"] == "generate_prompt_snippet"
                written = run_action(test)
                test.fetch("expect_contains", []).each { |fragment| expect(written).to include(fragment) }
                test.fetch("expect_absent", []).each { |fragment| expect(written).not_to include(fragment) }
                expect(run_action(test)).to eq(written) if test["expect_deterministic"]
              elsif test["action"] == "decompile"
                written = run_action(test)
                test.fetch("expect_contains", []).each { |fragment| expect(written).to include(fragment) }
                test.fetch("expect_absent", []).each { |fragment| expect(written).not_to include(fragment) }
                recompiled = parser_for(test).inference.compile(written, catalog: parser_for(test).catalog)
                expect(recompiled).to eq(test["messages"]) if test["expect_round_trip"]
                expect(recompiled).to eq(test["expect_recompiled"]) if test["expect_recompiled"]
              else
                actual = run_action(test)
                # Present but not compared: the wording is the implementation's.
                test.fetch("expect_present", []).each do |pointer|
                  *parents, key = pointer.delete_prefix("/").split("/").map { |part| part.match?(/\A\d+\z/) ? part.to_i : part }
                  container = parents.empty? ? actual : actual.dig(*parents)
                  expect(container).to include(key)
                  container.delete(key)
                end
                expect(actual).to eq(test["expect"])
              end
            end
          end
        end
      end
    end
  end
end
