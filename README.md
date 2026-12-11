# Terasering

Status: experimental.

Terasering is a small library of two allocators for hot paths: a bump arena and a typed pool with
generational handles. This repository is the Swift implementation. The language-neutral
specification is [SPEC.md](SPEC.md), and the conformance vectors are in [vectors/](vectors/).

- `Arena`: one block, a cursor, `alloc(size:align:)` returns an offset, `reset()` rewinds.
- `Pool<Element>`: fixed capacity, handles of `(index, generation)`, LIFO free list, O(1) operations.
- Both are noncopyable values that own their block and release it exactly once when they end.
- The library target has no dependencies and does not import Foundation.

Nothing here is a performance claim. Measured results, with toolchain versions and commands, will
be recorded in `docs/RESULTS.md`.

Requires Swift 6.2 or newer.
