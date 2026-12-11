# Golden format dumps

Source: https://github.com/yellow-hammer/samples-1c-platform
Commit: 2316a10d22663650ecef199bd5420efc90a083bd
Synced: 2026-12-10

Vendored subsets per format version 2.13–2.20:
- `cf-empty-infobase` — empty IB Configuration defaults / mobile list
- `cf-bare-objects` — bare metadata objects (e.g. Subsystem / UseOneCommand)
- `cf-object-nodes` — owner+child nodes (LineNumberLength, TypeReductionMode, indexes)

Rule: golden dumps are the source of truth for generation defaults and min-version maps.
Do not hand-edit XML under this tree; refresh from upstream and regenerate `format-profile.json`.
