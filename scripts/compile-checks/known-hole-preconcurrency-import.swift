// expect: compile
// KNOWN HOLE, opened by the client (found 2026-12-12; Swift 6.2.4 and 6.4.3). `@preconcurrency import` turns the
// compiler's refusal to share an Arena between threads into a warning, and on Swift 6.4.3 not even
// `.treatAllWarnings(as: .error)` turns it back. The arena's cursor and live-span count are then written by two
// threads without synchronization: allocations overlap and the count is lost. Measured: 75 to 1959 spans per run saw
// another thread's writes. Rule: build clients in Swift 6 language mode and never write `@preconcurrency import
// Terasering`. Swift 5 mode is refused since 0.5.1 (`fail-swift-5-language-mode`); this import is found by the
// `terasering-check` command plugin, not by the compiler. Only built here, not run. If the compiler starts to refuse
// it, update docs/SAFETY.md, USAGE and STABILITY.
@preconcurrency import Terasering

nonisolated func work(_ a: borrowing Arena) async -> Int {   // runs on the global executor, off the actor
    guard var s = try? a.allocate(Int.self, count: 8) else { return 0 }
    s[0] = 1
    return s[0]
}
actor Holder {
    var arena = try! Arena(capacity: 1 << 16)
    func offActor() async -> Int { await work(arena) }   // an error without @preconcurrency
}
