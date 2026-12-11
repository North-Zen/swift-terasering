# Changelog

All notable changes are listed here. The format follows Keep a Changelog. Versions follow semantic versioning once a
release is tagged. Before 1.0.0 the public API may change in any minor version.

## 0.2.0 (2026-12-11)

Pre-1.0: the API may still change. See docs/STABILITY.md for what is missing before 1.0.

Breaking changes are allowed before 1.0.0. This version changes the API of `Arena` and the minimum toolchain.

### Added
- Safe mode for `Arena`: `allocate(_:count:)` and `allocateBytes(size:align:)` return `MutableSpan<T>` and
  `MutableSpan<UInt8>` values that borrow the arena. The compiler rejects `reset()` while one is alive, and client code cannot
  return a span from a function. Checked by `scripts/check-safety-compile.sh`.
- `Pool.unsafeGet(index:)` and `Pool.unsafeSet(index:_:)` (unchecked access).
- Coverage guided fuzz target (`Fuzz/Fuzz.swift`, `scripts/fuzz-linux.sh`), run in CI for 60 seconds on every push,
  including the span paths.
- `docs/STABILITY.md`: the requirements for 1.0.0 and where each one stands.
- SPEC.md revision 1 and 17 more conformance vectors (33 cases in total). Decisions only; no operation changed behavior.
- The zero reference counting check and the timing script now cover both modes.
- Baseline benchmark against `UnsafeMutablePointer`, `Array`, class instances and a hand-written free list (`Bench/`, `scripts/bench-linux.sh`, `tools/malloc-count/`), with a validity check that every baseline really allocates.
- Strict memory safety: the library target is built with `.strictMemorySafety()` and has no warnings; `Arena` and `Pool` are `@safe`, and `unsafePointer(at:)`, `Pool.unsafeGet` and `Pool.unsafeSet` are `@unsafe`. Three more compile checks cover this. Further compile checks cover `AnyBitPattern` (a `Bool` and an enum are rejected, a user type can conform) and an arena held in a class property.

### Changed
- **Breaking:** `Arena.allocate(_:count:)` now takes `T: AnyBitPattern` instead of `T: BitwiseCopyable`. An independent read-through of the code found that safe code could read uninitialized memory as a `Bool`, an enum or a pointer, which have invalid bit patterns. The new `AnyBitPattern` protocol is adopted by the integer and floating point types (and `Int128`, `UInt128`); `Bool`, enums and pointers are rejected at compile time. SIMD vector types are not conformed by default.
- **Minimum toolchain is Swift 6.2** (`swift-tools-version: 6.2`), because spans that borrow the arena need lifetime
  dependencies. Support for Swift 6.0 and 6.1, added earlier in this unreleased series, is dropped again.
- `ScopeGuard` documentation says that `_ = ScopeGuard { ... }` runs the closure at once.
- `Arena.pointer(at:)` is renamed `Arena.unsafePointer(at:)`.
- The arena cursor now lives in the block (16 bytes of header), so that allocation can go through a shared borrow.
  Measured: the unsafe `alloc` loop in the harness is about 15 % slower than before (docs/RESULTS.md, section 8).
- The package enables the experimental `Lifetimes` feature for its own target.
- `allocateBytes` returns `MutableSpan<UInt8>`, not `MutableRawSpan`, because reading a `MutableRawSpan` from a borrowed arena crashed the Swift 6.2.4 optimizer on Linux.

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
