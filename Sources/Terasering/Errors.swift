/// Errors of `Arena`. The cases are the error names of the specification, in Swift naming style.
public enum ArenaError: Error, Equatable, Sendable {
    /// An argument is outside its allowed range.
    case invalidArgument
    /// The block could not be obtained from the system.
    case outOfMemory
    /// The request does not fit in the remaining space.
    case full
}

/// Errors of `Pool`. The cases are the error names of the specification, in Swift naming style.
public enum PoolError: Error, Equatable, Sendable {
    /// An argument is outside its allowed range.
    case invalidArgument
    /// The memory could not be obtained from the system.
    case outOfMemory
    /// Every slot is occupied.
    case full
    /// The handle's index is not a slot of this pool.
    case invalidHandle
    /// The slot is free, or has been reused since the handle was issued.
    case stale
}
