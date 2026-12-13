// expect: compile
// KNOWN HOLE in Swift itself (reported: swiftlang/swift#95425), not in Terasering (Swift 6.2.4 and 6.4.3; found 2026-12-12). An actor passes its stored
// Arena as a `borrowing` argument to an async function; during that function's `await` another call to the actor
// replaces the arena, which frees the old block, and the borrower then uses freed memory (AddressSanitizer:
// heap-use-after-free). The same happens with any noncopyable type that owns memory, with no library involved:
// Swift's run-time exclusivity check is per task, so the second task's write does not see the first task's borrow.
// This snippet is only built, not run (what it reads is undefined). If the compiler starts to refuse it, the hole is
// closed: update docs/SAFETY.md, USAGE and STABILITY.
import Terasering

actor Holder {
    var arena = try! Arena(capacity: 64)
    func work(_ a: borrowing Arena) async throws -> Int {
        try await Task.sleep(for: .milliseconds(100))
        return a.used                       // the old block may be freed here
    }
    func entry() async throws -> Int { try await work(arena) }   // the borrow of actor storage spans the await
    func replace() throws { arena = try Arena(capacity: 64) }    // a reentrant call ends the old arena's life
}
