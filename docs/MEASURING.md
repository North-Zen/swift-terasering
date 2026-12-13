# Measuring first: is allocation your cost?

Before adopting Terasering, find out whether memory allocation costs your program anything worth removing. Most of the
time it does not, and something else does. This page shows how to count allocations per request or per iteration on
Linux and on macOS. Labels: Measured (run here, with the output shown), Assessment (judgment), Not verified (the
command could not be run here).

## The lesson from the one real service measured so far

An actor based edge gateway was measured before adding the library (EXP-005, [RESULTS.md](RESULTS.md) section 12).
The cost of one cycle was not allocation as such: an `ISO8601DateFormatter` was created on every cycle. Creating it
once took a cycle from 53.1 µs to 2.36 µs, and from 401 allocations to 20 (Measured, Linux aarch64 container, Swift
6.2.4). After that fix, a reused `[UInt8]` was faster than the arena for that gateway (0.26 µs against 0.42 µs), and
the conclusion was not to add the library.

What to take from it (Assessment):
- Count allocations per request, then look at where they come from. A large count often points at one expensive
  object made again and again, and the fix is to make it once, not to change the allocator.
- Measure time per request too. An allocation count alone does not say what the allocations cost.
- After each fix, measure again. Only when many small, short-lived allocations remain, released together, and they
  show up in the time, is an arena worth trying ([CHOOSING.md](CHOOSING.md), step 5).

## The method: two runs, then subtract

Start-up allocates too (the runtime, metadata, the first `print`). So count twice, with a different amount of work,
and divide the difference:

    allocations per request = (count after N2 requests - count after N1 requests) / (N2 - N1)

Use a release build (`swift build -c release`): a debug build allocates in places the optimizer removes.

## Linux: `tools/malloc-count`

`tools/malloc-count/malloc-count.c` is a small preload library that counts calls to `malloc`, `calloc`, `realloc`,
`posix_memalign`, `aligned_alloc` and `memalign`, made by the program and by every library it loads, and prints
`MALLOCS <n>` on standard error when the process exits. Linux with glibc only. The repository's benchmark uses it to
check that its baselines really allocate (`scripts/bench-linux.sh`).

Build it once, then run your release binary under it. Set `LD_PRELOAD` on your program only, not on the build:

    clang -shared -fPIC -O2 tools/malloc-count/malloc-count.c -o /tmp/malloc-count.so
    LD_PRELOAD=/tmp/malloc-count.so ./.build/release/MyTool 1
    LD_PRELOAD=/tmp/malloc-count.so ./.build/release/MyTool 1001

Measured (`docker.io/library/swift:6.4.3` container on an Apple M1, a test program that builds one heap `String` per
iteration, the iteration count as its argument):

    total 74
    MALLOCS 94
    total 75967
    MALLOCS 1094

(1094 - 94) / 1000 = 1.0 allocation per iteration, as expected.

### A service

For a server or any long running process (Assessment, the steps were not run against a real service here):
1. Start the release binary with `LD_PRELOAD=/tmp/malloc-count.so`, send no requests (or a warm-up of N1), and stop
   it cleanly. Note `MALLOCS`.
2. Start it again, send the same warm-up plus N more requests of the kind you care about, stop it cleanly. Note
   `MALLOCS`.
3. The difference divided by N is the count per request.

The count is printed only when the process exits normally (returns from `main` or calls `exit`). A process killed by
a signal it does not handle prints nothing (Measured: a program waiting on its input and stopped with `SIGTERM`
printed no `MALLOCS` line). A service that handles `SIGTERM` and shuts down gracefully, as `ServiceLifecycle` based
services do, exits normally (Assessment, not run here). Make sure the requests have finished before you stop it.

### Where the allocations come from

The shim counts; it does not say where. To find the source on Linux, use a heap profiler that records call stacks,
for example `heaptrack ./.build/release/MyTool` or `valgrind --tool=massif` (Not verified: neither tool is in the
Swift container image). On macOS, `malloc_history` below shows the call stack of every allocation.

## macOS: `malloc_history` (works with the Command Line Tools)

The system logs every allocation with its call stack when `MallocStackLoggingNoCompact=1` is set, and
`malloc_history` lists the events. Use `NoCompact`: with plain `MallocStackLogging=1` an allocation that is freed
right away is dropped from the log, and short-lived allocations, the ones that matter here, disappear.

For a program that exits by itself, record a memory graph with the full history at exit, then count the allocation
events:

    MallocStackLoggingNoCompact=1 leaks --fullStackHistory --outputGraph=/tmp/run1.memgraph --atExit -- ./.build/release/MyTool 1
    MallocStackLoggingNoCompact=1 leaks --fullStackHistory --outputGraph=/tmp/run1000.memgraph --atExit -- ./.build/release/MyTool 1000
    malloc_history /tmp/run1.memgraph -allEvents | grep -c '^ALLOC'
    malloc_history /tmp/run1000.memgraph -allEvents | grep -c '^ALLOC'

Measured (Apple M1, macOS 26.5, Command Line Tools only, Swift 6.4.3, the same test program, 1 and 1000 iterations):
370 and 1369 `ALLOC` events, so (1369 - 370) / 999 = 1.0 per iteration. Without `--fullStackHistory`, or with
`MallocStackLogging=1` instead of `NoCompact`, both runs showed the same count (139 and 138), because the freed
allocations were not kept (Measured).

To see which call made them, group the events by their first frames in your code:

    malloc_history /tmp/run1000.memgraph -allEvents | grep '^ALLOC' \
      | grep -o '(MyTool) main | [^|]*|[^|]*' | sort | uniq -c | sort -rn | head

Measured on the test program: the top line was `1000 (prog) main | ... _StringGuts.grow(_:) | ...
_allocateStringStorage(codeUnitCapacity:)`, which names the string built on every iteration. Replace `(MyTool) main`
with the function that handles one request in your code.

For a service, start it with `MallocStackLoggingNoCompact=1`, send the requests, and while it is still running read
the history by process id (Measured with the test program waiting on its input: 367 and 1366 `ALLOC` events for 1 and
1000 iterations):

    MallocStackLoggingNoCompact=1 ./.build/release/MyService &
    malloc_history <pid> -allEvents | grep -c '^ALLOC'

The log grows quickly (every event is written to disk), so keep these runs short.

## macOS: Instruments, Allocations

With Xcode installed, the Allocations instrument shows the same events with a timeline, and the count of allocations
made between two points in time. From the command line (Not verified: `xctrace` is part of Xcode, and this Mac has
only the Command Line Tools):

    xcrun xctrace record --template 'Allocations' --output /tmp/run.trace --launch -- ./.build/release/MyTool 1000
    open /tmp/run.trace

In the Allocations track, select the time range of your requests and look at "# Transient" and "# Total" per
category, or the call tree. In Xcode, Product > Profile (Command I) opens the same
template for an app.

## What to do with the number

- Zero or a few allocations per request, and the time is elsewhere: Terasering will not help. Look at the time
  profile instead.
- Many allocations from one source (a formatter, a decoder, a regular expression made per request): make it once.
- Many small allocations of plain values per request, released together, and they show up in the time: go on with
  [CHOOSING.md](CHOOSING.md), from step 2. Then measure again with the same method after the change.
