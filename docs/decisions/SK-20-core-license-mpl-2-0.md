# SK-20 · Core license MPL-2.0

**Status:** **Decided** (Alex, Forge D-23) · **Updated:** 2026-12-09

**Decision:** **License the core MPL-2.0** (no engine code in it); engine packages carry their engine's license

With no engine code in it, the core can be MPL-2.0: anyone can build on the API (including apps that only use a permissive engine), and it's the piece Apple-platform companies could adopt. Engines keep their AGPL obligations, and apps that link an AGPL engine are AGPL either way. Decided 2026-12-09: **MPL-2.0** rather than the MIT first proposed, so any app (closed ones included) can use the core and GCodeKit while changes to their own files come back. MPL-2.0 combines with the AGPL engines (it allows secondary GPL-family licenses). Forge D-23 has the full license table.
