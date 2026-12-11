// expect-error: conformance of 'Arena' to 'Sendable' is unavailable
import Terasering

func share<T: Sendable & ~Copyable>(_ value: borrowing T) {}

func run() throws {
    let arena = try Arena(capacity: 16)
    share(arena)   // rejected: the library declares Arena's Sendable conformance unavailable
}
try run()
