# Express inference format: plan

Working notes for the `express-format` branch. Deleted in the last step; the
decisions move into commit messages.

## Goal

Let a model answer in A2UI Express, the compact notation upstream's SDKs use by
default, instead of the JSON we ask for today. Express compiles to ordinary
v1.0 messages, so validation, the message processor and the HTML renderer stay
as they are. Upstream measured a median of 297 output tokens for Express against
807 for JSON.

## Sources

- Express proposal: upstream `specification/proposals/express/a2ui_express.md`
- Grammar: `specification/inference_formats/express/Express.g4`
- Conformance suites: `conformance/agent/express/*.yaml`, run against fixtures
  in `conformance/test_data/`. Where the proposal and the suites disagree (the
  proposal writes `"v1.0"` and `null` for a skipped argument), the suites win.
- Harness rules: `conformance/conformance_harness_implementation_guide.md`
- Reference implementation: `python/a2ui_agent/src/a2ui/inference_formats/express`

## Steps

Each step is one commit, with rubocop and rspec clean. JSON stays the default
until step 9.

1. **Vendor.** `rake specification:refresh` also takes the grammar, the Express
   and Direct JSON conformance suites and the fixtures they load, keeping
   upstream's paths so the suites' relative paths resolve.
2. **Separate the format.** The JSON specifics (tags, workflow rules, schema
   section, compile, decompile, stream parser) move behind
   `InferenceFormats::Json`. `A2ui.format(inference: :json)` picks one.
   No behaviour change.
3. **Conformance harness.** One spec that loads a suite, dispatches each case
   by `action` and maps `expect_error` categories to our error classes. Start
   by running `direct_json/response_parser.yaml` and `direct_json/compiler.yaml`
   against the JSON format; record any cases we skip, with the reason.
4. **Express parser.** Hand-written lexer and recursive-descent parser for the
   grammar into a small AST. No ANTLR: there is no maintained Ruby runtime.
5. **Express compiler.** AST to v1.0 messages, driven by
   `express/compiler.yaml`:
   - positional arguments map to catalog properties in definition order,
     resolved through `allOf`/`$ref`; `_` and omitted arguments are left out
   - variable names become ids, inline components are hoisted as
     `<parent>_<property>[_<index>]`
   - `surface(...)` scopes: `root` means `createSurface` with `$/...` folded
     into `dataModel`; otherwise `updateComponents` plus one `updateDataModel`
     per assignment
   - upstream's source repairs before parsing: `--` comments, identifiers and
     paths a model split across lines
   - `Event`, `_template`, `?check`, system functions (`@index`), standalone
     calls as `callRendererFunction` with `call_<n>` ids, `deleteSurface`,
     `catalogId` overrides
6. **Response parsing.** `<a2ui>` framing per `express/response_parser.yaml`;
   `Parser`, `payload_in`, `prose_in` and `surfaces_in` work with either format.
7. **Decompiler.** Messages to Express per `express/decompiler.yaml`: the
   catalog's instructions and examples are JSON and must reach the model as
   Express.
8. **Prompt.** Signatures and rules from the catalog per
   `express/prompt_generator.yaml`, using the goldens in `test_data/skills`.
9. **Switch.** The demo moves to Express, then the gem default; README.

Later, when needed:

- **Direct JSON backlog**: the 42 cases listed in `spec/conformance_spec.rb`
  (no-block replies, missing opening tag recovery, PayloadFixer repairs,
  callRendererFunction checks).
- **Renderer and several catalogs**: `A2ui::Renderer` gives a surface one
  catalog, so it cannot draw a surface whose components name different ones.
  The agent half can write, validate and stream such a surface.
- **Newer rules upstream**: upstream's rules now let the model answer in
  plain text when no UI is needed, and teach `update=true` and `_` for skipped
  arguments. They arrive with the next `rake specification:refresh`, along with
  their goldens.
- **Per-line repair** with a fast model, from the proposal's error recovery
  section. The existing "hand the rejected payload back" loop covers it until
  latency says otherwise.

## Status

- [x] 0. Branch from `refresh-specification`, rebased onto `origin/main`
- [x] 1. Vendor
- [x] 2. Separate the format
- [x] 3. Conformance harness (Direct JSON: 29 pass, 42 in the backlog in
  `spec/conformance_spec.rb`, `wrap` has no runner)
- [x] 4. Parser
- [x] 5. Compiler (`express/compiler.yaml`: 127 pass, 12 in the backlog: v0.9,
  several catalogs, validator gaps, update-only blocks)
- [x] 6. Response parsing (`express/response_parser.yaml`: 17 pass, 17 in the
  backlog under the Direct JSON reasons, 5 `wrap`; the lexer skips strings and
  comments)
- [x] 7. Decompiler (`express/decompiler.yaml`: 47 pass, 5 in the backlog:
  several catalogs, v0.9; all 43 basic catalog examples round-trip)
- [x] 8. Prompt (both goldens match exactly; `express/prompt_generator.yaml`:
  14 pass, 13 in the backlog: several catalogs, v0.9, message allowlists,
  function pruning. With examples, 62k characters against 204k for JSON)
- [x] 9. Switch: the demo and README use Express; the gem default stays JSON,
  by decision
- [x] 10. Streaming (`express/response_streaming.yaml`: all 47 pass). Each
  chunk recompiles the complete statements and sends what changed, rather
  than porting upstream's scope session and renderer state
- [x] 11. v0.9.1, several catalogs, function pruning and message allowlists.
  The backlog has no reason left that is about Express alone; its Express
  cases wait on the response lexer and the validator, as Direct JSON's do.
  Upstream's v0.9 fixtures run as v0.9.1, the one earlier version we carry
