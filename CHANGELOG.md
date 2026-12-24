# Changelog

## 0.1.0 — 2026-12-24

- Added a native, single-origin Typesense client using the asynchronous MoonBit standard library.
- Implemented collection operations and document upserts, typed row receipts, and bounded ingestion from iterators.
- Added keyword, external-vector, hybrid and federated search. Individual query failures preserve adjacent results.
- Added protocol tests, a loopback fault harness and a live Typesense 30.2 scenario covering partial failure and repair.
- Documented the public API, failure modes and reproducible native setup for `dingjy6/typesense`.
