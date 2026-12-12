# Performance

## How it compares

Measured on one machine ([RESULTS.md](RESULTS.md), section 10): two loops, each written several ways, each
way checked to really allocate on every iteration, or not to, as its row says.

Loop 1: two short-lived scratch buffers per iteration, written, read, then released.

| Written with | Time per iteration |
| :-- | --: |
| `Arena`, unsafe mode | 0.82 ns |
| `Arena`, safe mode | 0.98 ns |
| `UnsafeMutablePointer.allocate` and `deallocate` | 21.8 ns |
| two small `Array` values | 71.0 ns |
| two class instances that outlive the iteration | 127.6 ns |

Two built-in options were measured later, on the same loop with Swift 6.4.3 ([RESULTS.md](RESULTS.md), section 15):
`withTemporaryAllocation` (SE-0524) took 0.36 ns, faster than the arena (0.82 ns in that session), and a reused
`Array` took 15.5 ns; neither allocates per iteration. For one buffer in one scope, use `withTemporaryAllocation`;
[CHOOSING.md](CHOOSING.md) explains when the arena is the better fit.

Loop 2: two values stored, read and freed per iteration, addressed by handles.

| Written with | Time per iteration |
| :-- | --: |
| `Pool`, with generation checks | 2.48 ns |
| a hand-written array with a free stack, unchecked | 3.00 ns |
| two class instances that outlive the iteration | 127.6 ns |

Class instances that do not leave the loop were removed completely by the optimizer (0.02 ns, no allocation at all). If
your allocations can be optimized away like that, you do not need this library. These numbers come from small
synthetic loops on one virtual machine, on AC power with Low Power Mode off; they are not a general speed claim.

Other packages exist. The closest one I found is `core-swift`, a larger library with a bump `Arena`, a
`GenerationalPool` and many more features, including Embedded Swift support. [COMPARISON.md](COMPARISON.md) describes
both, with a narrow measurement on two loops, its caveats, and when each one is the better choice. A web search
on 2026-12-11 also found the Swift syntax library's internal bump allocator and a registry listing for another
package that I could not verify. The same search found no arena or pool in the standard library or in
`swift-collections`, which is not proof that there is none.

## Cost of safe mode in 0.4.0

Measured on aarch64 Linux ([RESULTS.md](RESULTS.md), section 12), the Loop 1 benchmark: safe mode 0.84 ns per
iteration, unsafe mode 0.99 ns, the pool loop unchanged. Unsafe mode pays about 0.16 ns per `reset()` for the
live-span check. The tables above are from the 0.2.0 tree; differences of this size also move with how the optimizer
arranges the loop, so read them as "about 1 ns either way", not as a ranking.
