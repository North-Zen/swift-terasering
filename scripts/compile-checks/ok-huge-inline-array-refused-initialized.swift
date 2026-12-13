// expect: compile
// run-output: optional refused, nested refused, zeroed refused, zeroed nested refused, count 2^32 refused, used 0, small ok
// The 0.5.0 protection against the compiler's size of an InlineArray of 4 GiB or more (computed modulo 2^32, see
// ok-huge-inline-array-refused) holds for the initializing allocation too. The `nil` of an Optional of such an array
// can be made without touching the array, so allocate(repeating:count:) could otherwise be given one: its size is
// computed wrong as well (1 instead of 4 GiB + 1), and a region of that size would let safe code write past it once a
// value is stored. Built in release mode, where allocate is specialized for each type and sees the compiler's sizes.
import Terasering

func refused(_ body: () throws(ArenaError) -> Void) -> Bool {
    do { try body(); return false } catch .invalidArgument { return true } catch { return false }
}

if #available(macOS 26, *) {
    typealias Wrapped = InlineArray<536870912, UInt64>                 // 4 GiB, size computed as 0
    typealias Nested = InlineArray<65536, InlineArray<65536, UInt8>>   // 4 GiB of valid 64 KiB rows
    typealias Bools = InlineArray<4294967296, Bool>                    // a count of 2^32
    let arena = try Arena(capacity: 64)
    var words: [String] = []
    words.append(refused { () throws(ArenaError) in _ = try arena.allocate(repeating: Optional<Wrapped>.none, count: 1) } ? "optional refused" : "optional ACCEPTED")
    words.append(refused { () throws(ArenaError) in _ = try arena.allocate(repeating: Optional<Nested>.none, count: 1) } ? "nested refused" : "nested ACCEPTED")
    words.append(refused { () throws(ArenaError) in _ = try arena.allocateZeroed(Wrapped.self, count: 1) } ? "zeroed refused" : "zeroed ACCEPTED")
    words.append(refused { () throws(ArenaError) in _ = try arena.allocateZeroed(Nested.self, count: 1) } ? "zeroed nested refused" : "zeroed nested ACCEPTED")
    words.append(refused { () throws(ArenaError) in _ = try arena.allocate(repeating: Optional<Bools>.none, count: 1) } ? "count 2^32 refused" : "count 2^32 ACCEPTED")
    words.append("used \(arena.used)")
    var rows = try arena.allocate(repeating: InlineArray<4, Bool>(repeating: false), count: 2)
    rows[1][2] = true
    words.append(rows[1][2] && !rows[0][2] ? "small ok" : "small WRONG")
    print(words.joined(separator: ", "))
}
