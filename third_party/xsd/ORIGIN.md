# Designer XSD schemas

Source: https://github.com/yellow-hammer/namespace-forest
Path upstream: `schemas/designer/<version>/`
Commit: 3984b5abd5258b11bfb43174f0221e5c04299d99
Synced: 2026-12-10

Vendored versions: 2.13–2.20.

Role: additional validation of element admissibility.
When XSD conflicts with golden empty-IB dumps, golden wins and the exception is recorded in `scripts/lib/format-profile-allowlist.json`.
