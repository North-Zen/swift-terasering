# Changelog

All notable changes are listed here. The format follows Keep a Changelog. Versions follow semantic versioning once a
release is tagged. Before 1.0.0 the public API may change in any minor version.

## Unreleased

### Changed
- Minimum toolchain lowered from Swift 6.2 to Swift 6.0 (`swift-tools-version: 6.0`). No source changes. Tests, the
  sanitizer run and the zero reference counting check pass on Linux with Swift 6.0 and 6.1 as well.

### Added
- SPEC.md revision 1 and 17 more conformance vectors (33 cases in total). Decisions only; no operation changed behavior.
- Coverage guided fuzz target (`Fuzz/Fuzz.swift`, `scripts/fuzz-linux.sh`), run in CI for 60 seconds on every push.
- `docs/STABILITY.md`: the requirements for 1.0.0 and where each one stands.

## 0.1.1 (2026-12-11)

No code changes. License change only.

### Changed
- The license is now Apache License 2.0. Version 0.1.0 was published under the MIT license and stays available
  under those terms.

## 0.1.0 (2026-12-11)

First release. Experimental. First implementation of SPEC.md v0.1 in Swift.

### Added
- `Arena`: bump allocator over one block, noncopyable, offsets as results (SPEC section 3).
- `Pool<Element>`: fixed capacity pool with generational handles and a LIFO free list (SPEC section 4).
- `ScopeGuard`: runs a closure when its single owner ends.
- Typed errors `ArenaError` and `PoolError` (typed `throws`, no existential boxing).
- Conformance test that runs every case in `vectors/`.
- Model-based randomized tests, AddressSanitizer run, and a pass/fail zero reference counting check.

### Known limits
- Thread safety is not provided: one owner, external synchronization if shared.
- Capacity is fixed at creation. Element types must be `BitwiseCopyable`.
- The hot methods are `@inlinable`, so their bodies are part of the module interface.
- Tested on macOS and Linux only. Windows is not supported yet (a clear build error says so).
