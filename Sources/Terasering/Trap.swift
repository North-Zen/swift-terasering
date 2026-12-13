/// Stops the program with `message`.
///
/// The library's run-time checks call this instead of `precondition`, because a build with `-Ounchecked` removes a
/// `precondition` (the optimizer may then assume the condition holds) but keeps a call of `fatalError`. The check
/// itself stays in the caller as `if !condition { teraseringTrap(...) }`; this function is not inlined, so the message
/// costs nothing on the path where the check passes. Measured by the `trap-ounchecked-*` compile checks.
///
/// In an Embedded Swift build at `-Osize` the program stops without printing `message` (Measured, Swift 6.4.3,
/// scripts/check-embedded.sh); at `-Onone` it is printed.
@usableFromInline @inline(never)
internal func teraseringTrap(_ message: StaticString) -> Never {
    fatalError("\(message)")
}
