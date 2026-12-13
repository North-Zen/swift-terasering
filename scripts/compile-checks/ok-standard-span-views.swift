// expect: compile
// run-output: arena 60
import Terasering

// Code that works on arena memory through `span` and `mutableSpan` depends only on the standard `Span` and
// `MutableSpan` types: the two functions below never name a Terasering type, and the same functions run on an `Array`.
// So moving such code to another source of memory (for example an allocator that Swift may add one day) changes
// where the memory comes from, not the code that reads and writes it (docs/SWIFT-PLATFORM.md, "If Swift adds an arena").
func fill(_ view: inout MutableSpan<UInt32>) {
    for i in view.indices { view[i] = UInt32(i) * 4 }
}

func sum(_ view: Span<UInt32>) -> UInt32 {
    var total: UInt32 = 0
    for i in view.indices { total &+= view[i] }
    return total
}

func fromArena() throws -> UInt32 {
    let arena = try Arena(capacity: 64)
    var values = try arena.allocate(UInt32.self, count: 6)
    var writable: MutableSpan<UInt32> = values.mutableSpan
    fill(&writable)
    let readable: Span<UInt32> = values.span
    return sum(readable)
}

// Array.span and Array.mutableSpan need macOS 26 or newer on Apple platforms; the arena's views do not.
@available(macOS 26, iOS 26, tvOS 26, watchOS 26, visionOS 26, *)
func fromArray() -> UInt32 {
    var values = [UInt32](repeating: 0, count: 6)
    var writable: MutableSpan<UInt32> = values.mutableSpan
    fill(&writable)
    return sum(values.span)
}

print("arena \(try fromArena())")
if #available(macOS 26, iOS 26, tvOS 26, watchOS 26, visionOS 26, *) { print("array \(fromArray())") }
