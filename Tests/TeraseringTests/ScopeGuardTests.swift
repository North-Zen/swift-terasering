import Testing
@testable import Terasering

/// Records the order of events. A class is used on purpose: the guard's closure appends to it, and
/// tests are not part of the allocation-free surface.
private final class Recorder: @unchecked Sendable {
    var events: [String] = []
    func note(_ e: String) { events.append(e) }
}

/// A borrowing use of a guard, so that a "last use" exists without consuming the value.
private func inspect(_ g: borrowing ScopeGuard) {}

@Suite struct ScopeGuardTests {
    /// The guard's only use is the last statement of the scope. The closure still waits for the end of the scope.
    @Test func runsAtEndOfScope() {
        let log = Recorder()
        func scope() {
            let g = ScopeGuard { log.note("deinit") }
            log.note("body 1")
            log.note("body 2")
            inspect(g)
        }
        scope()
        log.note("after scope")
        #expect(log.events == ["body 1", "body 2", "deinit", "after scope"])
    }

    /// `consume` ends the guard's life at that statement, so the closure runs there and not at scope end.
    @Test func runsAtConsume() {
        let log = Recorder()
        func scope() {
            let g = ScopeGuard { log.note("deinit") }
            log.note("before consume")
            _ = consume g
            log.note("after consume")
        }
        scope()
        #expect(log.events == ["before consume", "deinit", "after consume"])
    }

    /// After the last use of the guard the closure is not run early: it still waits for the scope end.
    @Test func doesNotRunAfterLastUse() {
        let log = Recorder()
        func scope() {
            let g = ScopeGuard { log.note("deinit") }
            inspect(g)
            log.note("after last use")
            log.note("end of body")
        }
        scope()
        #expect(log.events == ["after last use", "end of body", "deinit"])
    }

    /// The closure runs exactly once, even when the guard is consumed and the scope then ends.
    @Test func runsExactlyOnce() {
        let log = Recorder()
        func scope() {
            let g = ScopeGuard { log.note("deinit") }
            _ = consume g
        }
        scope()
        #expect(log.events == ["deinit"])
    }

    /// A guard that is moved into a function parameter runs when that function ends.
    @Test func movedIntoFunction() {
        let log = Recorder()
        func take(_ g: consuming ScopeGuard) { log.note("in take") }
        func scope() {
            let g = ScopeGuard { log.note("deinit") }
            take(g)
            log.note("after take")
        }
        scope()
        #expect(log.events == ["in take", "deinit", "after take"])
    }
}
