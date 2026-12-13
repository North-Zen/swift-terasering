// expect-error: conformance of 'ChainedArena' to 'Sendable' is unavailable
import Terasering

func share<T: Sendable & ~Copyable>(_ value: borrowing T) {}

func run() throws {
    let arena = try ChainedArena(blockCapacity: 16)
    share(arena)   // rejected: the library declares ChainedArena's Sendable conformance unavailable
}
try run()
