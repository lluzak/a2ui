# Vendored A2UI specification assets

The JSON files in this directory are copied verbatim from the
[A2UI project](https://github.com/google/A2UI) and are licensed under the
Apache License, Version 2.0 (see `LICENSE`).

They are vendored rather than fetched at runtime so that the gem can build prompts
and validate payloads offline and deterministically.

Layout, per protocol version:

- `json/` — the protocol JSON Schemas (`server_to_client.json` /
  `agent_to_renderer.json`, `common_types.json`, the client-to-agent schemas and
  the capability schemas).
- `catalogs/basic/catalog.json` — the Basic Catalog component definitions.
- `catalogs/basic/examples/*.json` — few-shot examples, for putting in a prompt.
- `catalogs/basic/rules.txt` — extra catalog authoring rules for the prompt.

Only `v0_9_1` (the current production release) and `v1_0` are vendored; earlier
draft versions of the protocol are not supported.

To refresh, from the repository root:

    rake specification:refresh         # upstream main
    rake specification:refresh[abc1234] # a branch, tag or commit

That copies the schemas and the Basic Catalog over this directory and leaves
the result for you to read. Upstream changes the protocol, so a refresh is a
change to review, not a chore to wave through: read `git diff` before
committing it.

To refresh: copy `specification/<version>/{json,catalogs/basic}` out of the
upstream repository at the tag you want to track.
