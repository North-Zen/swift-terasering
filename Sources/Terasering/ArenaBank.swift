// Not part of an Embedded Swift build: `Mutex` (Synchronization) is not available there, and `withArena` is async
// (Measured, Swift 6.4.3: "cannot find 'Mutex' in scope", for the macOS host and the bare metal targets alike, see
// scripts/check-embedded.sh). `Arena`, `ChainedArena` and `Pool` need neither.
#if !hasFeature(Embedded)
import Synchronization

/// Errors of `ArenaBank`. `Failure` is the error type of the closure given to `withArena`; `take()` uses `Never`.
public enum ArenaBankError<Failure: Error>: Error {
    /// Every arena the bank may hand out is out (the `limit` given at creation is reached).
    case exhausted
    /// No arena was out spare and a new one could not be created (its block could not be obtained).
    case outOfMemory
    /// The closure given to `withArena` threw this error. The arena was given back before it was rethrown.
    case body(Failure)
}

extension ArenaBankError: Equatable where Failure: Equatable {}

/// Spare arenas for code that runs in several tasks or threads at once: each caller gets an arena of its own.
///
/// An arena is handed out by moving it (`take()` returns it with `sending`), never by lending it, and comes back by
/// moving it again (`giveBack(_:)`). While it is out the caller holds it in a local variable, where the compiler
/// checks every span from it, also across an `await`, and no other task can reach it. Two callers never get the same
/// arena: the bank hands out an arena only once until it comes back.
///
/// `withArena` does both steps around a closure, so that the arena cannot be forgotten. Prefer it.
///
/// The bank keeps up to `spareLimit` arenas of `arenaCapacity` bytes. When none is spare, `take()` creates a new
/// one, unless `limit` arenas are already out, in which case it throws `exhausted` (it never waits). An arena that
/// comes back is reset and kept if there is room among the spares; otherwise its block is released.
///
/// A lock protects the bank's own list of spare arenas, held only while an arena is taken from or put on that list.
/// The arenas themselves have no lock and need none: each one has a single owner at a time.
@available(swift, introduced: 6.0, message: "Terasering needs Swift 6 language mode: in Swift 5 mode the compiler does not stop two threads from sharing an arena or a pool (docs/SAFETY.md)")
@safe public final class ArenaBank: Sendable {
    /// The capacity in bytes of every arena the bank creates.
    public let arenaCapacity: Int
    /// The most spare arenas the bank keeps. Arenas that come back beyond that are released.
    public let spareLimit: Int
    /// The most arenas out at the same time, or `nil` for no limit.
    public let limit: Int?

    private let state: Mutex<Spares>

    /// Creates a bank and `spares` arenas of `arenaCapacity` bytes each, which are the spares it keeps.
    /// - Parameters:
    ///   - arenaCapacity: the capacity of each arena, greater than 0.
    ///   - spares: the number of arenas created now and the most spare arenas kept later, 0 or more.
    ///   - limit: the most arenas out at the same time, at least 1, or `nil` (the default) for no limit: when no
    ///     arena is spare, `take()` then creates a new one.
    /// - Throws: `invalidArgument` if an argument is outside its range, `outOfMemory` if a block cannot be obtained
    ///   (the arenas created before are released).
    public init(arenaCapacity: Int, spares: Int, limit: Int? = nil) throws(ArenaError) {
        guard arenaCapacity > 0, spares >= 0 else { throw .invalidArgument }
        if let limit, limit < 1 { throw .invalidArgument }
        guard !MemoryLayout<Arena>.stride.multipliedReportingOverflow(by: spares).overflow else { throw .invalidArgument }
        var list = Spares(slots: spares)
        for _ in 0..<spares { list.push(try Arena(capacity: arenaCapacity)) }
        self.arenaCapacity = arenaCapacity
        self.spareLimit = spares
        self.limit = limit
        self.state = Mutex(list)
    }

    /// The number of spare arenas the bank holds now. Another task can change it right after the call.
    public var spareCount: Int { state.withLock { $0.count } }

    /// The number of arenas out now (taken and not given back). Another task can change it right after the call.
    public var outCount: Int { state.withLock { $0.out } }

    /// Hands out an arena of `arenaCapacity` bytes with `used` 0: a spare one, or a new one if none is spare.
    /// The caller owns it until it gives it back with `giveBack(_:)`. An arena that is not given back is released
    /// when its owner ends, and still counts as out for `limit`.
    /// - Throws: `exhausted` if `limit` arenas are out, `outOfMemory` if a new arena cannot be created.
    public func take() throws(ArenaBankError<Never>) -> sending Arena {
        var moving = Moving()
        let allowed = state.withLock { (list: inout sending Spares) -> Bool in
            if let limit, list.out >= limit { return false }
            list.out += 1
            moving.arena = list.pop()
            return true
        }
        guard allowed else { throw .exhausted }
        if let spare = moving.arena.take() { return spare }
        // No spare: create one outside the lock, so that other tasks are not held up by the system allocator.
        do { return try Arena(capacity: arenaCapacity) } catch {
            state.withLock { list in list.out -= 1 }
            throw .outOfMemory
        }
    }

    /// Runs `body` with an arena from the bank and gives the arena back afterwards, also when `body` throws.
    /// The arena is a local of this call that `body` gets as `inout`: no span from it can leave `body` (the compiler
    /// refuses), and no other task can reach it.
    /// - Throws: `exhausted` or `outOfMemory` as `take()`, before `body` runs; `body(error)` if `body` throws.
    public func withArena<Result: ~Copyable, Failure: Error>(
        _ body: (inout Arena) throws(Failure) -> sending Result
    ) throws(ArenaBankError<Failure>) -> sending Result {
        var arena = try takeForBody(Failure.self)
        let result: Result
        do { result = try body(&arena) } catch {
            giveBack(arena)
            throw .body(error)
        }
        giveBack(arena)
        return result
    }

    /// The same as `withArena(_:)` for an `async` closure. The closure runs in the caller's isolation (an actor's
    /// method can use it and still touch the actor's state). The arena stays a local of this call across every
    /// `await` in `body`, so another call to the same actor cannot reset or replace it.
    nonisolated(nonsending)
    public func withArena<Result: ~Copyable, Failure: Error>(
        _ body: (inout Arena) async throws(Failure) -> sending Result
    ) async throws(ArenaBankError<Failure>) -> sending Result {
        var arena = try takeForBody(Failure.self)
        let result: Result
        do { result = try await body(&arena) } catch {
            giveBack(arena)
            throw .body(error)
        }
        giveBack(arena)
        return result
    }

    internal func takeForBody<Failure: Error>(_: Failure.Type) throws(ArenaBankError<Failure>) -> sending Arena {
        do { return try take() } catch {
            switch error {
            case .exhausted: throw .exhausted
            case .outOfMemory: throw .outOfMemory
            }
        }
    }

    /// Takes back an arena: resets it, and keeps it as a spare if there is room, its capacity is `arenaCapacity` and it
    /// owns its block; otherwise its life ends here (and it releases its block, if it owns one). An arena over caller
    /// memory (`Arena(region:)`) is never kept, so the bank never hands out memory the caller may have reused. No span
    /// from it can be alive here: the compiler refuses to move an arena while a span borrows it.
    public func giveBack(_ arena: consuming sending Arena) {
        arena.reset()
        guard arena.capacity == arenaCapacity, arena.ownsBlock else {
            state.withLock { list in if list.out > 0 { list.out -= 1 } }
            return
        }
        var moving = Moving(arena)
        state.withLock { (list: inout sending Spares) in
            if list.out > 0 { list.out -= 1 }
            if list.count < list.slots, let arena = moving.arena.take() { list.push(arena) }
        }
    }
}

/// Carries an arena into the bank's lock. An arena has one owner and its block is reachable only through it, so
/// moving it to another task is safe (that is what `sending` checks for a local); this wrapper says so for an arena
/// that crosses into the lock's closure, where the compiler cannot follow the move.
internal struct Moving: ~Copyable, @unchecked Sendable {
    var arena: Arena?
    init() { arena = nil }
    init(_ arena: consuming Arena) { self.arena = .some(arena) }
}

/// The spare arenas: a fixed buffer of `slots` arenas, of which the first `count` are initialized.
@safe internal struct Spares: ~Copyable {
    let buffer: UnsafeMutablePointer<Arena>
    let slots: Int
    var count = 0
    /// Arenas handed out and not given back.
    var out = 0

    init(slots: Int) {
        self.slots = slots
        unsafe buffer = UnsafeMutablePointer<Arena>.allocate(capacity: max(slots, 1))
    }

    mutating func push(_ arena: consuming Arena) {
        unsafe (buffer + count).initialize(to: arena)
        count += 1
    }

    mutating func pop() -> Arena? {
        guard count > 0 else { return nil }
        count -= 1
        return unsafe (buffer + count).move()
    }

    deinit {
        unsafe buffer.deinitialize(count: count)
        unsafe buffer.deallocate()
    }
}
#endif
