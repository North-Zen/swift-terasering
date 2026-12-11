/// Runs a closure exactly once when the guard's life ends.
///
/// The guard is noncopyable, so there is one owner. The closure runs when the owner goes out of scope,
/// or earlier if the owner is given to `consume`. It cannot run twice, because the value cannot be copied
/// and a consumed value cannot be used again.
///
/// The closure is stored as a closure value, so creating a guard with a capturing closure may allocate.
/// A guard is meant for setup and teardown code, not for the hot path.
///
/// Writing `_ = ScopeGuard { ... }` ends the guard's life at once, so the closure runs immediately. Bind the guard to
/// a name (`let cleanup = ScopeGuard { ... }`) to keep it until the end of the scope.
@available(*, deprecated, message: "ScopeGuard leaves Terasering in 0.4.0: it is not about allocation. Use `defer`, or copy this 20 line type into your project (Apache-2.0).")
public struct ScopeGuard: ~Copyable {
    private let action: () -> Void

    public init(_ action: @escaping () -> Void) {
        self.action = action
    }

    deinit {
        action()
    }
}
