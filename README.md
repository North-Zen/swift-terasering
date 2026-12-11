<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/logo-white.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/logo-dark.png">
    <img src="docs/assets/logo-dark.png" alt="Terasering: arena and pool allocators" width="420">
  </picture>
</h1>

Status: experimental.

Terasering is a small library of two allocators for hot paths: a bump arena and a typed pool with
generational handles. This repository is the Swift implementation. The language-neutral
specification is [SPEC.md](SPEC.md), and the conformance vectors are in [vectors/](vectors/).

- `Arena`: one block and a cursor. Safe mode hands out spans (`allocate(_:count:)`, `allocateBytes(size:align:)`); unsafe mode hands out offsets (`alloc(size:align:)`). `reset()` rewinds.
- `Pool<Element>`: fixed capacity, handles of `(index, generation)`, LIFO free list, O(1) operations.
- Both are noncopyable values that own their block and release it exactly once when they end.
- The library target has no dependencies and does not import Foundation.

## Two modes

**Safe mode** (the default way to use `Arena`). `arena.allocate(UInt64.self, count: 4)` returns a `MutableSpan` that
borrows the arena. Measured by `scripts/check-safety-compile.sh`, the compiler:
- accepts several spans alive at the same time,
- rejects `reset()` while a span is alive, so a span cannot be used after a reset,
- rejects returning a span from a function in client code,
- rejects using an `Arena` or a `Pool` after it was moved into a concurrent task (so one cannot be shared), and accepts the move itself.

Span indices are checked. Cost (Measured, one loop, [docs/RESULTS.md](docs/RESULTS.md), section 8): no reference
counting and no allocation in the loop, and about 2 % more time than unsafe mode there. It is not zero extra work: each
access checks its index.

**Unsafe mode.** `alloc(size:align:)` returns an offset and `unsafePointer(at:)` turns it into an address. Nothing
checks them. An offset used after `reset`, or outside the block, is the caller's error. `Pool.unsafeGet(index:)` and
`unsafeSet(index:_:)` skip the occupancy and generation checks.

`Pool` has one mode: its checked API returns values, never pointers, so a stale or invalid handle is an error, not a
memory access.

## What it does not provide

- Zeroing or initialization of memory. `Arena` memory is whatever the block contained.
- Destruction of elements. `Pool<Element>` requires `BitwiseCopyable`: plain bytes, no references.
- Protection against using an arena offset after `reset` (unsafe mode only; safe mode spans are protected by the compiler).
- Locking. `Arena` and `Pool` have no synchronization. They are not `Sendable`, so the compiler stops you from sharing one between concurrent tasks, but nothing makes concurrent access to a shared one safe.
- Growth. Capacity is fixed at creation.
- Generation wrap: a pool handle can name another value only after the 32-bit generation of its slot wraps,
  after 4294967296 frees of that single slot.

## Evidence

Measured results with toolchain versions and commands are in [docs/RESULTS.md](docs/RESULTS.md). Observed
`deinit` timing of `ScopeGuard` is in [NOTES.md](NOTES.md). Nothing is claimed beyond what is recorded there.

## Tests

`./scripts/test.sh` (adds the Testing framework path when only the Command Line Tools are installed).
The conformance test runs every case in `vectors/`.

Requires Swift 6.2 or newer. Safe mode needs the compiler's lifetime dependency feature, which is still experimental in Swift 6.2; the package enables it for its own target, and code that only calls the library does not need to enable anything (Measured: `scripts/check-safety-compile.sh` builds consumers without the flag). See [docs/STABILITY.md](docs/STABILITY.md). Measured: tests, the sanitizer run, the compile checks and the zero reference counting check pass on Linux with Swift 6.2 and 6.4.3 (aarch64 locally, x86_64 in CI), and tests pass on macOS with Swift 6.2. Usage is in [docs/USAGE.md](docs/USAGE.md),
changes are in [CHANGELOG.md](CHANGELOG.md), and contributions are described in [CONTRIBUTING.md](CONTRIBUTING.md).

## Installation

```swift
.package(url: "https://github.com/North-Zen/swift-terasering.git", from: "0.1.1"),
// then, in a target:
.product(name: "Terasering", package: "swift-terasering"),
```

## License

Apache License 2.0. See [LICENSE](LICENSE). Version 0.1.0 was published under the MIT license; later versions are
under Apache-2.0.
