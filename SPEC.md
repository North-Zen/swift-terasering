# Terasering Specification (v0.1, draft, revision 1)

Terasering is a small library of two allocators for hot paths: a bump **arena** and a typed **pool** with generational handles. This document is the language-neutral specification. Each language implements it natively (no shared core, no bindings). An implementation conforms when it passes every case in `vectors/` and meets the rules in sections 3 to 6.

Status: draft, written before any implementation. Nothing in this document is measured. Claims about cost are requirements for implementations, to be checked by tests, not facts.

## 1. Goals and non-goals

Goals:
1. Allocation and release in a hot path with no per-object heap allocation, no reference counting and no garbage collection involved.
2. Cleanup tied to the lifetime of one owner (RAII style), enforced by the language where the language can enforce it.
3. A tiny API that can be ported to any language that gives access to raw memory.

Non-goals (v0):
- Thread safety. An arena or pool has one owner. Sharing across threads needs external synchronization.
- Element destructors. Element types are trivial: plain values with no references, no ownership and nothing to run on release.
- Growth. Capacity is fixed at creation.
- General-purpose allocation. These are special-purpose tools.

## 2. Terms

| Term | Meaning |
| :-- | :-- |
| Block | The single contiguous region of memory an arena or pool owns. |
| Owner | The one value that is responsible for releasing the block. |
| Offset | A position in bytes from the start of the block. Specification results are expressed as offsets so that ports can compare them without comparing addresses. |
| Trivial type | A type whose values are plain bytes: no references, no ownership, no cleanup. |
| Handle | A small value that names a pool slot: an index plus a generation. |

All integers in this document are non-negative unless stated. A negative or out of range argument (for example a negative `capacity`, `size` or `align`, or a pool `capacity` above 4294967295) is `InvalidArgument`. Ports with unsigned argument types cannot represent such a value, so for them this case cannot occur. "Fail" means the operation returns the named error and changes no state.

## 3. Arena

An arena owns one block of `capacity` bytes and a cursor, the number of bytes consumed so far (`used`).

### 3.1 Creation

`create(capacity)`

- `capacity` must be greater than 0, otherwise fail with `InvalidArgument`.
- If the block cannot be obtained, fail with `OutOfMemory`. Creation must use an allocation that reports failure to the caller instead of ending the program. Where the platform defers failure (overcommit), `OutOfMemory` may not be observable for a very large request. That is not a conformance failure.
- The block start is aligned to at least 16 bytes.
- Initial state: `used = 0`. Block contents are unspecified.

### 3.2 Allocation

`alloc(size, align)` returns an offset.

Preconditions, checked in this order:
1. `size` must be greater than 0, otherwise `InvalidArgument`.
2. `align` must be a power of two, greater than 0 and at most 16, otherwise `InvalidArgument`.

Both failures give the same error, so the order between them is not observable. Both preconditions are checked before the algorithm below, so an invalid argument is reported as `InvalidArgument` even when the arena is full.

Algorithm:
1. `start = alignUp(used, align)`
2. `end = start + size`
3. If the arithmetic overflows, or `end > capacity`, fail with `Full`.
4. Otherwise set `used = end` and return `start`.

Rules:
- A failed allocation leaves `used` unchanged.
- Because the block start is aligned to 16 and `align <= 16`, an aligned offset is an aligned address.
- Returned memory is not zeroed and not initialized.
- Allocations never overlap while the arena has not been reset.

### 3.3 Reset

`reset()` sets `used = 0`. Every offset returned before the reset is invalid afterwards. Block contents are unspecified. Reset never fails and never releases the block.

### 3.4 Queries

`used()` returns the current cursor. `capacity()` returns the creation capacity.

### 3.5 Release

The block is released exactly once, when the owner ends. There is no public operation that releases it earlier except ending the owner's life. After release the arena cannot be used. Languages with ownership types should make a second release and use after release impossible at compile time. Other languages must make them an immediate, defined failure where practical.

## 4. Pool

A pool owns a fixed array of `capacity` slots for one trivial element type, plus a free list.

### 4.1 Handle

A handle is `(index, generation)`, both unsigned 32-bit integers.

### 4.2 Slot state

Each slot has: an element value, an `occupied` flag, and a `generation` counter. All slots start with `occupied = false` and `generation = 0`.

### 4.3 Creation

`create(capacity)`

- `capacity` must be at least 1 and at most 4294967295, otherwise `InvalidArgument`.
- If the memory cannot be obtained, fail with `OutOfMemory` (same rule as section 3.1 for allocations that report failure and for overcommit). The maximum is a limit of the handle format, not a promise that a pool of that capacity can be created: creation is O(capacity) and the bookkeeping of a very large pool needs many gigabytes, so `OutOfMemory` is expected there.
- The free list is a stack. Initially slot 0 is on top, then slot 1, and so on up to `capacity - 1`.

### 4.4 Operations

`allocate(value)` returns a handle.
- If the free list is empty, fail with `Full`.
- Otherwise pop the top slot `i`, store `value`, set `occupied = true`, and return `(i, generation of slot i)`.

`free(handle)`
- If `handle.index >= capacity`, fail with `InvalidHandle`.
- If the slot is not occupied, or `handle.generation` differs from the slot's generation, fail with `Stale`.
- Otherwise set `occupied = false`, increment the slot's generation by 1 (wrapping to 0 after 4294967295), and push the slot on top of the free list.

`get(handle)` returns the value.
- Same validity checks as `free` (`InvalidHandle`, then `Stale`). Does not change state.

`set(handle, value)`
- Same validity checks as `free`. On success stores `value`. Does not change the generation.

`count()` returns the number of occupied slots. `capacity()` returns the creation capacity.

`reset()`
- Every occupied slot becomes unoccupied and its generation is incremented by 1 (with the same wrap rule).
- The free list is rebuilt in the initial order (slot 0 on top, then 1, and so on).
- Every handle issued before the reset is now stale. Reset never fails.

### 4.5 Required behavior

- Free slots are reused in LIFO order: the most recently freed slot is the next one allocated. The vectors depend on this.
- A handle never refers to a value other than the one it was issued for, except after the 32-bit generation of its slot wraps (after 4294967296 frees of that single slot). This limit must be documented by implementations.
- All operations are O(1), except `create` and `reset`, which are O(capacity).

### 4.6 Release

Same rule as section 3.5.

## 5. Guarantees and non-guarantees

An implementation must provide:
1. **No allocation after creation.** `alloc`, `reset`, and all pool operations perform no memory allocation. Only `create` and the final release touch the system allocator.
2. **No reference counting or collection work in the hot path.** For languages that have such mechanisms, a test must show zero such operations per iteration of a loop that uses the allocator (see section 7).
3. **Deterministic cleanup.** The block is released when the owner ends, not at an unspecified later time.
4. **Defined failure.** Every failure listed above is reported through the language's normal error channel and never as silent corruption.

An implementation does not provide, and its documentation must say so:
- Zeroing or initialization of memory.
- Destruction of elements.
- Protection against use of an arena offset after `reset`.
- Thread safety.

## 6. Naming and API shape

Names in this document are the canonical operation names: `create`, `alloc`, `reset`, `used`, `capacity`, `allocate`, `free`, `get`, `set`, `count`. A port uses the naming style of its language but keeps the operation set and the error names (`InvalidArgument`, `OutOfMemory`, `Full`, `InvalidHandle`, `Stale`). Typed convenience layers (for example allocating `N` values of a type) may be added on top but are outside the specification.

## 7. Conformance

An implementation conforms when:
1. It passes every case in `vectors/arena.json` and `vectors/pool.json`.
2. It documents the behaviors listed under non-guarantees.
3. It includes a check of guarantee 5.1 and 5.2 appropriate to its language (for example call counts, disassembly or a profiler), with the toolchain version recorded. Runtime counters always show start-up constants, so "zero per iteration" means: the count for a run of at least 100000 iterations equals the count for a run of 1 iteration. The loop must also check, for example with a checksum, that no error path ran, so that it measures the success path.
4. It tests the generation wrap rule (sections 4.4 and 4.5) by any means, for example a test-only way to set a slot's generation, because no vector can run 4294967296 frees.

### 7.1 Vector format

Each file has `suite` (`"arena"` or `"pool"`) and `cases`. Each case has `name` and `capacity`, and either `ops`, a non-empty list run in order against a fresh instance, or `create_error` (below). Each op has `op` plus arguments, an optional `as` (a name to bind the op's returned handle to, pool only), and `expect`.

| `op` (arena) | Arguments | Success `expect` |
| :-- | :-- | :-- |
| `alloc` | `size`, `align` | `{"offset": n}` |
| `reset` | none | `{"ok": true}` |
| `used` | none | `{"value": n}` |

| `op` (pool) | Arguments | Success `expect` |
| :-- | :-- | :-- |
| `allocate` | `value` | `{"handle": {"index": i, "generation": g}}` |
| `free` | `handle` | `{"ok": true}` |
| `get` | `handle` | `{"value": v}` |
| `set` | `handle`, `value` | `{"ok": true}` |
| `count` | none | `{"value": n}` |
| `reset` | none | `{"ok": true}` |

A `handle` argument is either a name bound earlier with `as`, or a literal `{"index": i, "generation": g}`. Pool element values (`value`) are integers that fit in a signed 32-bit integer, so every port can use its natural integer type for them. Other numbers (capacities, sizes, handle indices and generations) can be larger, up to 9007199254740991, the largest integer every JSON reader keeps exactly. A case may carry a `note` field, and readers ignore unknown fields. A port whose argument type cannot hold a value used in a case (for example 4294967296 as a capacity in a language with 32-bit integers) may skip that case and must say so in its report. A failing op has `expect` of the form `{"error": "<Name>"}`. Creation errors are tested by cases that set `create_error`, with no `ops`: `{"capacity": 0, "create_error": "InvalidArgument"}`.

## 8. Open questions

1. Should the arena offer `mark` and `rewind` (partial reset)? Not in v0.
2. Should arena alignment above 16 be supported? Not in v0, because it needs a stronger block alignment.
3. Should the pool offer an iterator over occupied slots? Not in v0.
4. A growable pool and a chain of arenas are deliberately left out of v0.
5. The license of the implementations is not decided.

## Revision history

- Revision 1 (2026-12-11): decisions from the first port (Swift): negative and out of range arguments, the unobservable check order, fallible allocation and overcommit, the cost of pool creation, the range of vector values, the wrap test requirement and the definition of "zero per iteration". Added 17 vectors. No change to the behavior of any operation.
- Revision 1, wording fix (2026-12-11): section 7.1 now says that a case has either `ops` or `create_error`, and that only pool element values are limited to 32 bits; vector notes point to section 7.1. Found by an independent review. No change to any operation or vector expectation.
