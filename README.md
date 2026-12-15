<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://pub-42330cf3fbf341e59d14230c0d5d68b4.r2.dev/swift-terasering/logo-white.png">
    <source media="(prefers-color-scheme: light)" srcset="https://pub-42330cf3fbf341e59d14230c0d5d68b4.r2.dev/swift-terasering/logo-dark.png">
    <img src="https://pub-42330cf3fbf341e59d14230c0d5d68b4.r2.dev/swift-terasering/logo-dark.png" alt="Terasering: arena and pool allocators" width="420">
  </picture>
</h1>

Status: experimental (0.x). The API may still change in a minor version; see [docs/STABILITY.md](docs/STABILITY.md).

Terasering is a small Swift library for hot paths: a bump `Arena` and a typed `Pool` with generational handles, with
no reference counting in the loops, typed errors, and release at a known point. The language-neutral specification is
[SPEC.md](SPEC.md).

## Installation

<!-- compile: manifest -->
```swift
.package(url: "https://github.com/archmageio/swift-terasering.git", .upToNextMinor(from: "0.5.5")),
// then, in a target:
.product(name: "Terasering", package: "swift-terasering"),
```

Swift 6.4 or newer, Swift 6 language mode. macOS 15+ and Linux are tested. Before 1.0.0 a minor version may break the
API, so `.upToNextMinor` keeps you on one minor version until you choose to move.

## Arena, safe mode

<!-- compile -->
```swift
import Terasering

var arena = try Arena(capacity: 4096)
do {
    var numbers = try arena.allocate(UInt64.self, count: 4)   // an ArenaSpan<UInt64> over 32 bytes
    var flags = try arena.allocate(UInt8.self, count: 16)     // several spans can be alive at once
    numbers[0] = 42
    flags[15] = 1
    print(numbers[0], flags.count)
}                                                              // the spans end here
arena.reset()                                                  // refused while a span is alive
```

## Arena, unsafe mode

<!-- compile -->
```swift
import Terasering

var arena = try Arena(capacity: 4096)
let a = try arena.allocateOffset(byteCount: 8, alignment: 8)     // offset 0, not checked afterwards
unsafe arena.unsafePointer(at: a).storeBytes(of: 42 as UInt64, as: UInt64.self)
print(unsafe arena.unsafePointer(at: a).load(as: UInt64.self))
arena.reset()                                                    // every offset above is invalid now
```

## Pool

<!-- compile -->
```swift
import Terasering

var pool = try Pool<Int>(capacity: 1024)
let h = try pool.allocate(7)          // a Pool<Int>.Handle
try pool.set(h, to: 8)
print(try pool.get(h))                // 8
let old = try pool.free(h)            // 8, the value the slot held
do { _ = try pool.get(h) } catch { print(error, old) }   // stale
```

## An arena in an actor

<!-- compile -->
```swift
import Terasering

enum EncoderError: Error { case busy, arena(ArenaError) }

actor Encoder {
    var arena: Arena? = try! Arena(capacity: 4096)

    func encode(count: Int) async throws(EncoderError) -> UInt8 {
        guard var local = arena.take() else { throw .busy }   // another call has it out
        var result: UInt8 = 0
        var failure: ArenaError? = nil
        do throws(ArenaError) {
            var span = try local.allocate(UInt8.self, count: count)
            span[0] = 7
            await Task.yield()             // other calls may run, none can reach `local`
            result = span[0]
        } catch { failure = error }
        local.reset()
        arena = consume local              // put back, also after an error
        if let failure { throw .arena(failure) }
        return result
    }
}

print(try await Encoder().encode(count: 8))
```

Keep the arena in a local while it is in use. Never pass an arena or a pool that an actor or a global stores to an
`async` function, and do not write `@preconcurrency import Terasering` (`swift package terasering-check` finds it in
CI): [docs/SAFETY.md](docs/SAFETY.md) explains why.

## Documentation

- [docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md): how the arena, the pool and the layers on top work, in diagrams.
- [docs/USAGE.md](docs/USAGE.md): the API in more detail, element types, ownership, errors, renames.
- [docs/SAFETY.md](docs/SAFETY.md): safe and unsafe mode, the conditions for the guarantees, known holes, what the
  library does not provide.
- [docs/PERFORMANCE.md](docs/PERFORMANCE.md): measured comparisons and the cost of safe mode.
- [docs/TESTING.md](docs/TESTING.md): tests, evidence, toolchains and platforms.
- [docs/CHOOSING.md](docs/CHOOSING.md): which tool to pick, step by step, and when not to use Terasering.
- [docs/SWIFT-PLATFORM.md](docs/SWIFT-PLATFORM.md): what Swift 6.4 already offers, and when to use it instead.
- [docs/STABILITY.md](docs/STABILITY.md): what 1.0.0 still needs.
- [docs/RESULTS.md](docs/RESULTS.md): every measurement, with commands and toolchain versions.
- [docs/COMPARISON.md](docs/COMPARISON.md), [CHANGELOG.md](CHANGELOG.md), [CONTRIBUTING.md](CONTRIBUTING.md),
  [SPEC.md](SPEC.md) and [vectors/](vectors/).

## License

Apache License 2.0. See [LICENSE](LICENSE). Version 0.1.0 (commit `41eed5b`; its tag was removed) was published
under the MIT license; later versions are under Apache-2.0.
