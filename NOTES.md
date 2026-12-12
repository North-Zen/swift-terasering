# Notes

Labels: Measured (run here, output seen), Hypothesis, Assessment.

## ScopeGuard: when does deinit run?

`ScopeGuard` was deprecated in 0.3.0 and removed in 0.4.0; these notes stay as a record of the measurement.

Toolchain: Apple Swift 6.2.3 (swiftlang-6.2.3.3.21), arm64-apple-macosx26.0, debug build, `scripts/test.sh`.
Tests: `Tests/TeraseringTests/ScopeGuardTests.swift` (removed with the type in 0.4.0; see tag 0.3.0). Each test records events in order and compares the list.

| Situation | Observed order | Label |
| :-- | :-- | :-- |
| Guard created, used only by the last statement, scope ends | body 1, body 2, deinit, after scope | Measured |
| `_ = consume g` in the middle of a scope | before consume, deinit, after consume | Measured |
| Borrowing use (`inspect(g)`), then more statements | after last use, end of body, deinit | Measured |
| `consume` then scope end | deinit once | Measured |
| `take(g)` where the parameter is `consuming` | in take, deinit, after take | Measured |

What this shows (Measured, debug build only): for a noncopyable value with a `deinit`, the closure runs at the end of
the scope, not right after the last use, and `consume` ends the life at that statement.

Release builds (Measured): the same five tests also pass with `-c release -Xswiftc -enable-testing` on macOS
(Swift 6.2.3) and on Linux (Swift 6.2.4). So the order in the table above holds under `-O` for these cases. It is
still only these five cases: other code shapes were not tried.
