# How Terasering works

This page shows, in diagrams, how the library turns the specification into Swift types. Each diagram follows the code in `Sources/Terasering/` as of release 0.5.5. Measured results are in [RESULTS.md](RESULTS.md); the safety model in prose is in [SAFETY.md](SAFETY.md).

## 1. Overview

Every owner is a noncopyable value (`~Copyable`). Creation is the only step that obtains memory, and the end of the owner's life releases it. The compiler, not a run time check, rules out a second release and any use after `consume`.

```mermaid
flowchart LR
    subgraph create_time["Creation: the only allocation"]
        ai["Arena(capacity:)<br/>Arena(region:)"]
        pi["Pool(capacity:)<br/>Pool(capacity:region:)"]
    end
    subgraph hot["Hot path: no allocation, no reference counting"]
        aops["allocate, allocateZeroed, allocateBytes<br/>allocateOffset, reset, used"]
        pops["allocate, free, get, set, count, reset"]
    end
    subgraph end_time["End of life"]
        ad["deinit releases the block once<br/>a region from the caller is not released"]
        pd["deinit releases the block once<br/>a region from the caller is not released"]
    end
    ai --> aops --> ad
    pi --> pops --> pd
```

## 2. What the compiler checks, and what the program checks

```mermaid
flowchart TB
    subgraph compile_side["Compile time"]
        c1["~Copyable owners: one owner,<br/>no second release, no use after consume"]
        c2["ArenaSpan is ~Escapable and borrows the arena:<br/>reset() refused while a span is alive in a local"]
        c3["Arena is not Sendable:<br/>sharing it between tasks is refused"]
        c4["Element types: FullyInhabited, ArenaElement,<br/>BitwiseCopyable for Pool"]
        c5["Typed throws: ArenaError, PoolError"]
        c6["A pool handle carries its element type:<br/>it does not fit a pool of another type"]
    end
    subgraph run_side["Run time, kept with -Ounchecked"]
        r1["reset() or end of life while a span is alive,<br/>for an arena in an actor or a global: trap"]
        r2["ArenaSpan index out of range: trap"]
        r3["InlineArray size the compiler got wrong:<br/>allocate throws invalidArgument"]
    end
    compile_side ~~~ run_side
```

The traps call `fatalError` through one function, `teraseringTrap`, instead of `precondition`, because `-Ounchecked` removes a `precondition` and keeps `fatalError`.

## 3. Arena

### 3.1 The block

The cursor and the number of live spans live in the block itself, in a 16 byte header. That is what lets `allocate` run through a shared borrow while several spans are alive, and keeps the span count right when the arena value is moved.

```mermaid
flowchart LR
    subgraph block["One block, start aligned to 16"]
        direction LR
        h1["cursor<br/>8 bytes"]
        h2["live spans<br/>8 bytes"]
        d["data: capacity bytes<br/>offsets count from here"]
        h1 --- h2 --- d
    end
    src1["Arena(capacity:)<br/>posix_memalign, released in deinit"] --> block
    src2["Arena(region:)<br/>memory from the caller, never released"] --> block
```

### 3.2 Two modes over one cursor

Safe mode returns a span that borrows the arena. Unsafe mode returns the offset the specification describes. Both move the same cursor, so they can be mixed.

```mermaid
flowchart TB
    subgraph safe["Safe mode"]
        s1["allocate(T.self, count:)<br/>T: FullyInhabited, memory not initialized"]
        s2["allocateZeroed(T.self, count:)<br/>T: FullyInhabited, bytes set to 0"]
        s3["allocate(repeating:count:)<br/>T: ArenaElement, every value written"]
        s4["allocateBytes(byteCount:alignment:)"]
    end
    subgraph unsafe_mode["Unsafe mode"]
        u1["allocateOffset(byteCount:alignment:)"]
    end
    bump["bump: size > 0, alignment a power of two in 1...16,<br/>start = alignUp(cursor, alignment), end = start + size,<br/>overflow or end > capacity is full, cursor unchanged"]
    s1 --> bump
    s2 --> bump
    s3 --> bump
    s4 --> bump
    u1 --> bump
    bump --> span["ArenaSpan or ArenaValues<br/>live spans + 1, checked subscript"]
    bump --> off["Int offset<br/>not checked"]
    off --> u2["unsafePointer(at:)<br/>the address, valid until reset"]
```

### 3.3 Life of a span

```mermaid
sequenceDiagram
    participant C as Caller
    participant A as Arena
    participant S as ArenaSpan
    C->>A: allocate(Int.self, count: 4)
    A->>S: borrow, live spans 0 to 1
    A-->>C: span
    C->>S: span[0] = 7
    C->>A: reset()
    Note over C,A: arena in a local: compile error<br/>arena in an actor or global: trap, live spans is 1
    C->>S: span ends
    S->>A: live spans 1 to 0
    C->>A: reset()
    Note over A: cursor 0, block kept
```

### 3.4 Which element types are allowed

The arena hands out memory that may hold any bytes. Safe mode therefore picks the method by what the type can tolerate.

```mermaid
flowchart TB
    t(["element type T"]) --> fi{"every bit pattern a valid value?<br/>FullyInhabited: integers, floats, InlineArray of those"}
    fi -- yes --> any["allocate, allocateZeroed or allocate(repeating:)"]
    fi -- no --> ae{"ArenaElement?<br/>Bool, enums, optionals"}
    ae -- yes --> rep["allocate(repeating:count:) only<br/>every value is written first"]
    ae -- no --> none["not accepted by the arena"]
```

## 4. Pool

### 4.1 Block layout

`Pool<Element: BitwiseCopyable>` keeps four regions in one block. The block start is aligned to 16, or to the alignment of `Element` if that is larger.

```mermaid
flowchart LR
    subgraph block["One block"]
        direction LR
        e["elements<br/>capacity x Element"]
        g["generations<br/>capacity x UInt32"]
        o["occupied<br/>capacity x Bool"]
        f["free stack<br/>capacity x UInt32, slot 0 on top"]
        e --- g --- o --- f
    end
```

### 4.2 Handles

`PoolHandle<Element>` is an index and a generation, both `UInt32`. Its element type is part of its type, so a handle from a `Pool<Int>` does not compile as an argument to a `Pool<Float>`. A handle from another pool of the same element type is checked like any other handle.

```mermaid
flowchart TB
    h(["get, set or free with a handle"]) --> r{"index < capacity?"}
    r -- no --> ih["PoolError.invalidHandle"]
    r -- yes --> o{"occupied, and<br/>generation equal?"}
    o -- no --> st["PoolError.stale"]
    o -- yes --> op{"which call?"}
    op -- get --> g["return the value"]
    op -- set --> s["replace the value<br/>generation unchanged"]
    op -- free --> fr["return the value<br/>occupied = false, generation &+= 1<br/>index pushed on the free stack"]
```

Free slots are reused last in, first out. `reset()` raises the generation of every occupied slot and restores the initial free stack, so every earlier handle becomes stale. `unsafeGet(at:)` and `unsafeSet(at:to:)` skip the handle check.

## 5. Layers outside the specification

Section 6 of the specification allows typed layers on top. Two of them change how arenas are obtained, never how one arena behaves.

```mermaid
flowchart TB
    subgraph bank["ArenaBank: Sendable, one arena per task"]
        b1["take() moves an arena out, sending"]
        b2["withArena { arena in ... } gives it back,<br/>also when the closure throws"]
        b3["giveBack(_:) resets it, keeps it as a spare<br/>or releases it"]
        b4["a lock guards only the list of spares;<br/>the arenas need none, each has one owner"]
    end
    subgraph chained["ChainedArena: grows"]
        c1["a request that does not fit gets a new block"]
        c2["each new block is twice the previous one,<br/>up to maximumBlockCapacity"]
        c3["blocks never move: earlier spans stay valid"]
        c4["safe mode only, no offsets"]
    end
```

## 6. Results

The conformance test loads every case in `vectors/` and runs it against `Arena` or `Pool`. Arguments are `Int`, which holds every value in the vector files, so no case needs the skip that section 7.1 of the specification allows.

```mermaid
flowchart LR
    v["vectors/*.json"] --> load["VectorLoader"]
    load --> run["run each op against Arena or Pool"]
    run --> cmp{"same result and state<br/>as expected?"}
    cmp -- yes --> pass["pass"]
    cmp -- no --> fail["fail"]
```

Measured results and how they were taken are in [RESULTS.md](RESULTS.md): all 33 cases of `vectors/` run (section 12), the hot path makes no reference counting or allocation call (`scripts/check-zero-arc.sh`, from section 1), and the checks that must survive `-Ounchecked` (section 13). Platforms and toolchains are listed in [TESTING.md](TESTING.md).
