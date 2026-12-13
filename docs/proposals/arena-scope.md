# Proposal: temporary scopes in an arena

Status: proposal, not implemented, not scheduled. Nothing here is part of the library or of `SPEC.md`. Like
`ChainedArena`, this would be an addition outside the specification, so `Arena` and its fast path stay as they are.

## The need

Some work needs scratch memory for a short step inside a longer one: parse a request, and while parsing, build a
temporary table that is not needed once the step ends. Today there are two choices:

- allocate the scratch memory from the same arena, where it stays until the next `reset()`;
- use a second arena for the scratch work.

A scope gives the scratch memory back at the end of the step, while everything allocated before the step stays valid.

## Why not a plain `rewind(to:)`

`reset()` is `mutating`, so in safe mode the compiler refuses it while any `ArenaSpan` from the arena is alive
(Measured, `scripts/check-safety-compile.sh`). A `mutating rewind(to: mark)` would meet the same rule: it could only be
called when no span at all is alive, and then it gives nothing that `reset()` does not. A rewind that is not `mutating`
would have to trust the caller that no span from after the mark is alive, which is the unsafe mode's contract, not the
safe mode's.

## Proposed shape (Hypothesis: not compiled yet)

```swift
extension Arena {
    /// Runs `body` with this arena; memory allocated inside `body` is given back when `body` returns.
    /// Spans allocated before the call stay valid. A span from inside `body` cannot leave it.
    public func withScope<R: ~Copyable, E: Error>(_ body: (borrowing Arena) throws(E) -> R) throws(E) -> R
}
```

How it would work:

1. Save the cursor and the live span count.
2. Run `body`. `allocate` does not need `mutating`, so `body` allocates through the shared borrow as it does today.
3. When `body` returns or throws: if the live span count is not the saved one, trap (a span from the scope is still
   alive, which the compiler should already have refused). Otherwise put the saved cursor back.

The memory before the saved cursor is never touched, so spans from before the scope stay valid. Scopes nest: each one
saves and restores its own cursor.

For the unsafe mode (offsets), a pair `mark() -> Int` and `unsafe rewind(to:)` with the caller's promise is enough.

## Questions to settle first

1. Does the compiler stop an `ArenaSpan` from leaving the closure? It depends on the lifetime of the `borrowing`
   parameter. This needs compile checks that must refuse, in `scripts/compile-checks/`, before any code.
2. Cost: two loads at entry and a compare and a store at exit, outside the fast path of `allocate` (Hypothesis,
   measure with `scripts/bench-linux.sh`).
3. Same API on `ChainedArena`? Restoring there also means going back to an earlier block (Assessment: possible, more
   work, decide separately).
4. Name: `withScope`, `withTemporaryScope` or `scoped`.

## Plan

1. Compile checks for question 1 (must refuse: a span escaping the closure; must accept: an outer span used inside).
2. Implementation in `Arena` only, with tests for nesting, throwing bodies and the trap.
3. Benchmark A/B against the current release.
4. Release as a 0.5.x patch if all three hold.
