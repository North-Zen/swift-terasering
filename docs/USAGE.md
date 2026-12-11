# Usage

```swift
import Terasering

// Arena: one block, bump allocation, offsets.
var arena = try Arena(capacity: 4096)
let a = try arena.alloc(size: 8, align: 8)          // offset 0
arena.pointer(at: a).storeBytes(of: 42 as UInt64, as: UInt64.self)
let b = try arena.alloc(size: 16, align: 16)        // offset 16
arena.reset()                                        // every offset above is invalid now

// Pool: fixed capacity, generational handles.
var pool = try Pool<Int>(capacity: 1024)
let h = try pool.allocate(7)
try pool.set(h, 8)
let v = try pool.get(h)                              // 8
try pool.free(h)
// pool.get(h) now throws PoolError.stale
```

## Ownership

`Arena`, `Pool` and `ScopeGuard` are noncopyable. The block is released exactly once, when the owner ends. To end it
earlier, use `consume`:

```swift
var arena = try Arena(capacity: 4096)
_ = consume arena          // block released here; using `arena` afterwards does not compile
```

## Errors

Operations use typed `throws`. `Arena` throws `ArenaError` (`invalidArgument`, `outOfMemory`, `full`). `Pool` throws
`PoolError` (`invalidArgument`, `outOfMemory`, `full`, `invalidHandle`, `stale`). A failed call changes no state.

## What to know before using it

- Arena memory is not zeroed or initialized. Pool slots hold only the values you store.
- Elements are not destroyed. `Pool<Element>` needs `Element: BitwiseCopyable`. Put plain values in an arena.
- `Arena.pointer(at:)` does not check its argument in release builds. Use only offsets returned by `alloc` since the last `reset`.
  An offset used after `reset` is not detected.
- No thread safety. Use one owner, or add your own synchronization.
- A pool handle can name another value only after the 32-bit generation of its slot wraps, after 4294967296 frees of
  that single slot.
- `Pool.init` is O(capacity) and touches the bookkeeping of every slot. Very large capacities need memory for that.
- `ScopeGuard` allocates when its closure captures values. It is for setup and teardown, not for the hot path.
- Measured results and their limits are in [RESULTS.md](RESULTS.md).
