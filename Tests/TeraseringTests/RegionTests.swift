import Testing
@testable import Terasering

// Arena(region:) and Pool(capacity:region:): an arena or a pool over memory the caller provides.
// The region is allocated here and released here, after the arena or pool has ended: if the arena or pool released it
// too, that is a double free (malloc stops the program on macOS; AddressSanitizer reports it in the Linux run).

/// A region of `count` bytes that starts `skip` bytes after an address aligned to 16, filled with 0xAB (memory from a
/// real allocator is not zeroed), passed to `body` and released afterwards.
private func withRegion<R: ~Copyable, E: Error>(
    count: Int, skip: Int, _ body: (UnsafeMutableRawBufferPointer) throws(E) -> R
) throws(E) -> R {
    let whole = UnsafeMutableRawBufferPointer.allocate(byteCount: skip + count, alignment: 16)
    defer { whole.deallocate() }
    whole.initializeMemory(as: UInt8.self, repeating: 0xAB)
    return try body(UnsafeMutableRawBufferPointer(rebasing: whole[skip...]))
}

private func arenaError(_ body: () throws(ArenaError) -> Void) -> ArenaError? {
    do { try body(); return nil } catch { return error }
}

private func poolError(_ body: () throws(PoolError) -> Void) -> PoolError? {
    do { try body(); return nil } catch { return error }
}

/// The address of the arena's data start.
private func dataAddress(_ arena: borrowing Arena) -> UInt { UInt(bitPattern: arena.unsafePointer(at: 0)) }

@Suite struct ArenaRegionTests {
    @Test(arguments: [0, 1, 8, 15])
    func placesTheHeaderAtTheFirstAlignedAddress(skip: Int) throws {
        try withRegion(count: 100, skip: skip) { region throws(ArenaError) in
            let arena = try Arena(region: region)
            let padding = (16 - skip) % 16
            #expect(arena.capacity == 100 - padding - 16)
            #expect(dataAddress(arena) == UInt(bitPattern: region.baseAddress!) + UInt(padding + 16))
            #expect(dataAddress(arena) % 16 == 0)
            let owns = arena.ownsBlock
            #expect(!owns)
        }
    }

    @Test func theHeaderIsZeroedOverPoisonedMemory() throws {
        try withRegion(count: 64, skip: 0) { region throws(ArenaError) in
            let arena = try Arena(region: region)
            #expect(arena.used == 0 && arena.liveSpanCount == 0)
            // All 16 header bytes are 0, whatever the size of Int.
            for k in 0..<16 { #expect(region[k] == 0) }
        }
    }

    /// The capacity of an arena over a region of `count` bytes at `skip`, or the error.
    private func capacity(count: Int, skip: Int) -> Result<Int, ArenaError> {
        do throws(ArenaError) {
            return .success(try withRegion(count: count, skip: skip) { region throws(ArenaError) in
                try Arena(region: region).capacity
            })
        } catch { return .failure(error) }
    }

    @Test func refusesARegionWithNoDataByte() {
        // Aligned start: 16 bytes are only the header.
        #expect(capacity(count: 16, skip: 0) == .failure(.invalidArgument))
        #expect(capacity(count: 17, skip: 0) == .success(1))
        // One byte past an aligned address: 15 bytes of padding, then the header.
        #expect(capacity(count: 31, skip: 1) == .failure(.invalidArgument))
        #expect(capacity(count: 32, skip: 1) == .success(1))
        // 15 bytes past: 1 byte of padding.
        #expect(capacity(count: 17, skip: 15) == .failure(.invalidArgument))
        #expect(capacity(count: 18, skip: 15) == .success(1))
        // Fewer bytes than the padding alone.
        #expect(capacity(count: 3, skip: 1) == .failure(.invalidArgument))
    }

    @Test func refusesAnEmptyRegion() {
        #expect(arenaError { () throws(ArenaError) in
            _ = try Arena(region: UnsafeMutableRawBufferPointer(start: nil, count: 0))
        } == .invalidArgument)
        #expect(arenaError { () throws(ArenaError) in
            try withRegion(count: 0, skip: 0) { region throws(ArenaError) in _ = try Arena(region: region) }
        } == .invalidArgument)
    }

    @Test func endingTheArenaLeavesTheRegionToTheCaller() throws {
        try withRegion(count: 64, skip: 3) { region throws(ArenaError) in
            do {
                let arena = try Arena(region: region)
                var span = try arena.allocate(UInt8.self, count: 4)
                for i in span.indices { span[i] = UInt8(0x10 + i) }
            }
            // The arena has ended. Its data started 13 + 16 bytes into the region; the bytes are still there, and the
            // region is released by withRegion (a second release would stop the program).
            #expect(region[29] == 0x10 && region[32] == 0x13)
        }
    }

    @Test func spansResetAndFullWorkAsWithAnOwnedBlock() throws {
        try withRegion(count: 16 + 64, skip: 0) { region throws(ArenaError) in
            var arena = try Arena(region: region)
            #expect(arena.capacity == 64)
            do {
                var words = try arena.allocate(UInt32.self, count: 8)
                let flags = try arena.allocate(repeating: true, count: 4)
                let zeros = try arena.allocateZeroed(UInt64.self, count: 2)
                words[7] = 7
                let (w, f, z) = (words[7], flags[3], zeros[1])
                #expect(w == 7 && f && z == 0)
                #expect(arena.liveSpanCount == 3)
            }
            #expect(arena.used == 56)   // 32 + 4, padded to 40, + 16
            #expect(arenaError { () throws(ArenaError) in _ = try arena.allocateOffset(byteCount: 9, alignment: 1) } == .full)
            arena.reset()
            #expect(arena.used == 0)
            let offset = try arena.allocateOffset(byteCount: 64, alignment: 16)
            #expect(offset == 0)
        }
    }

    @Test func aRegionArenaCanBeMoved() throws {
        try withRegion(count: 48, skip: 5) { region throws(ArenaError) in
            let arena = try Arena(region: region)
            let moved = consume arena
            let span = try moved.allocateZeroed(UInt8.self, count: 8)
            let last = span[7]
            #expect(last == 0 && moved.capacity == 48 - 11 - 16)
        }
    }

    @Test func aBankKeepsNoRegionArena() throws {
        let bank = try ArenaBank(arenaCapacity: 64, spares: 2)
        _ = try bank.take()
        let before = bank.spareCount
        let whole = UnsafeMutableRawBufferPointer.allocate(byteCount: 16 + 64, alignment: 16)
        defer { whole.deallocate() }
        // `giveBack` takes the arena with `sending`; a region rebuilt from the address is not tied to `whole`, which
        // is released below (a second release by the bank would stop the program).
        let address = Int(bitPattern: whole.baseAddress)
        let arena = try Arena(region: UnsafeMutableRawBufferPointer(start: UnsafeMutableRawPointer(bitPattern: address),
                                                                     count: 16 + 64))
        #expect(arena.capacity == bank.arenaCapacity)
        bank.giveBack(arena)
        #expect(bank.spareCount == before)
    }

    @Test func ownedArenasStillOwnTheirBlock() throws {
        let arena = try Arena(capacity: 8)
        let owns = arena.ownsBlock
        #expect(owns)
    }
}

@Suite struct PoolRegionTests {
    @Test func regionByteCount() {
        #expect(Pool<UInt64>.regionByteCount(capacity: 0) == nil)
        #expect(Pool<UInt64>.regionByteCount(capacity: -1) == nil)
        #expect(Pool<UInt64>.regionByteCount(capacity: Int(UInt32.max) + 1) == nil)
        #expect(Pool<UInt64>.regionByteCount(capacity: Int(UInt32.max)) != nil)
        // 4 slots of UInt64: 32 bytes of elements, 16 of generations, 4 flags, 16 of free list (at 52 rounded to 52),
        // plus up to 15 bytes of padding.
        let total = Pool<UInt64>.layout(capacity: 4)!.total
        #expect(Pool<UInt64>.regionByteCount(capacity: 4) == total + 15)
    }

    @Test(arguments: [0, 1, 8, 15])
    func worksInARegionOfRegionByteCountAtAnyStart(skip: Int) throws {
        let count = Pool<UInt64>.regionByteCount(capacity: 5)!
        try withRegion(count: count, skip: skip) { region throws(PoolError) in
            var pool = try Pool<UInt64>(capacity: 5, region: region)
            let owns = pool.ownsBlock
            #expect(!owns && pool.capacity == 5 && pool.count == 0)
            let padding = (16 - skip) % 16
            #expect(UInt(bitPattern: pool.elements) == UInt(bitPattern: region.baseAddress!) + UInt(padding))
            #expect(UInt(bitPattern: pool.elements) % 16 == 0)
            var handles: [PoolHandle<UInt64>] = []
            for i in 0..<5 { handles.append(try pool.allocate(UInt64(i) * 3)) }
            #expect(handles.map(\.index) == [0, 1, 2, 3, 4])
            #expect(handles.allSatisfy { $0.generation == 0 })  // generations zeroed over poisoned memory
            #expect(poolError { () throws(PoolError) in _ = try pool.allocate(9) } == .full)
            #expect(try pool.free(handles[2]) == 6)
            #expect(poolError { () throws(PoolError) in _ = try pool.get(handles[2]) } == .stale)
            #expect(try pool.allocate(10) == PoolHandle(index: 2, generation: 1))
            pool.reset()
            #expect(pool.count == 0)
            #expect(try pool.allocate(1) == PoolHandle(index: 0, generation: 1))
        }
    }

    @Test func refusesARegionTooSmall() throws {
        let total = Pool<UInt32>.layout(capacity: 3)!.total
        #expect(poolError { () throws(PoolError) in
            try withRegion(count: total - 1, skip: 0) { region throws(PoolError) in
                _ = try Pool<UInt32>(capacity: 3, region: region)
            }
        } == .invalidArgument)
        #expect(poolError { () throws(PoolError) in
            try withRegion(count: total, skip: 0) { region throws(PoolError) in
                _ = try Pool<UInt32>(capacity: 3, region: region)
            }
        } == nil)
        // One byte past an aligned address, 15 bytes of padding come first.
        #expect(poolError { () throws(PoolError) in
            try withRegion(count: total + 14, skip: 1) { region throws(PoolError) in
                _ = try Pool<UInt32>(capacity: 3, region: region)
            }
        } == .invalidArgument)
        #expect(poolError { () throws(PoolError) in
            try withRegion(count: total + 15, skip: 1) { region throws(PoolError) in
                _ = try Pool<UInt32>(capacity: 3, region: region)
            }
        } == nil)
        // Fewer bytes than the padding alone.
        #expect(poolError { () throws(PoolError) in
            try withRegion(count: 3, skip: 1) { region throws(PoolError) in
                _ = try Pool<UInt32>(capacity: 3, region: region)
            }
        } == .invalidArgument)
    }

    @Test func refusesAnInvalidCapacityOrAnEmptyRegion() throws {
        withRegion(count: 256, skip: 0) { region in
            #expect(poolError { () throws(PoolError) in _ = try Pool<UInt8>(capacity: 0, region: region) } == .invalidArgument)
            #expect(poolError { () throws(PoolError) in _ = try Pool<UInt8>(capacity: -2, region: region) } == .invalidArgument)
            #expect(poolError { () throws(PoolError) in
                _ = try Pool<UInt8>(capacity: Int(UInt32.max) + 1, region: region)
            } == .invalidArgument)
            // A capacity whose pool is far larger than the region: refused, nothing written past the region.
            #expect(poolError { () throws(PoolError) in
                _ = try Pool<UInt8>(capacity: Int(UInt32.max), region: region)
            } == .invalidArgument)
        }
        #expect(poolError { () throws(PoolError) in
            _ = try Pool<UInt8>(capacity: 1, region: UnsafeMutableRawBufferPointer(start: nil, count: 0))
        } == .invalidArgument)
    }

    @Test func endingThePoolLeavesTheRegionToTheCaller() throws {
        try withRegion(count: 64, skip: 0) { region throws(PoolError) in
            do {
                var pool = try Pool<UInt32>(capacity: 2, region: region)
                _ = try pool.allocate(0xDEAD_BEEF)
            }
            #expect(region.load(as: UInt32.self) == 0xDEAD_BEEF)
        }
    }

    @Test func ownedPoolsStillOwnTheirBlock() throws {
        let pool = try Pool<UInt8>(capacity: 2)
        let owns = pool.ownsBlock
        #expect(owns)
    }
}
