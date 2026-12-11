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

- `Arena`: one block, a cursor, `alloc(size:align:)` returns an offset, `reset()` rewinds.
- `Pool<Element>`: fixed capacity, handles of `(index, generation)`, LIFO free list, O(1) operations.
- Both are noncopyable values that own their block and release it exactly once when they end.
- The library target has no dependencies and does not import Foundation.

## What it does not provide

- Zeroing or initialization of memory. `Arena` memory is whatever the block contained.
- Destruction of elements. `Pool<Element>` requires `BitwiseCopyable`: plain bytes, no references.
- Protection against using an arena offset after `reset`.
- Thread safety. One owner, external synchronization if shared.
- Growth. Capacity is fixed at creation.
- Generation wrap: a pool handle can name another value only after the 32-bit generation of its slot wraps,
  after 4294967296 frees of that single slot.

## Evidence

Measured results with toolchain versions and commands are in [docs/RESULTS.md](docs/RESULTS.md). Observed
`deinit` timing of `ScopeGuard` is in [NOTES.md](NOTES.md). Nothing is claimed beyond what is recorded there.

## Tests

`./scripts/test.sh` (adds the Testing framework path when only the Command Line Tools are installed).
The conformance test runs every case in `vectors/`.

Requires Swift 6.0 or newer. Measured: tests, the sanitizer run and the zero reference counting check pass on Linux with Swift 6.0, 6.1, 6.2 and 6.4.3 (aarch64 locally, x86_64 in CI), and tests pass on macOS with Swift 6.2. Usage is in [docs/USAGE.md](docs/USAGE.md),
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
