// expect: compile
// run-output: flags 3 of 4 true, heading west, costs nil 7, cell open, zeroed sum 0, point 1.5
// Initializing allocation (added after 0.5.2): allocate(repeating:count:) takes ArenaElement types, which may have invalid
// bit patterns (Bool, enums, optionals), because every value is written before the span is returned;
// allocateZeroed(_:count:) takes FullyInhabited types, for which all zero bits are a valid value. Built in release mode.
import Terasering

enum Direction { case north, east, south, west }
extension Direction: ArenaElement {}   // the caller's promise: no InlineArray of 4 GiB or more inside

struct Cell { var open: Bool; var heading: Direction; var cost: Int32? }
extension Cell: ArenaElement {}

struct Point { var x: Float; var y: Float }
extension Point: FullyInhabited {}
extension Point: ArenaElement {}       // a type may conform to both

var arena = try Arena(capacity: 1024)
var words: [String] = []
do {
    var flags = try arena.allocate(repeating: true, count: 4)
    flags[2] = false
    var n = 0
    for i in flags.indices where flags[i] { n += 1 }
    words.append("flags \(n) of \(flags.count) true")
    let headings = try arena.allocate(repeating: Direction.west, count: 3)
    words.append("heading \(headings[2])")
    var costs = try arena.allocate(repeating: Int32?.none, count: 2)
    costs[1] = 7
    words.append("costs \(costs[0].map(String.init) ?? "nil") \(costs[1]!)")
    let cells = try arena.allocate(repeating: Cell(open: true, heading: .east, cost: nil), count: 2)
    words.append(cells[1].open ? "cell open" : "cell closed")
}
arena.reset()
do {
    var dirty = try arena.allocate(UInt8.self, count: 1024)
    for i in dirty.indices { dirty[i] = 0xEE }
}
arena.reset()
do {
    var zeros = try arena.allocateZeroed(UInt64.self, count: 128)   // the whole block, which held 0xEE bytes
    var sum: UInt64 = 0
    for i in zeros.indices { sum |= zeros[i] }
    words.append("zeroed sum \(sum)")
    zeros[0] = 1
}
arena.reset()
do {
    let points = try arena.allocate(repeating: Point(x: 1.5, y: 0), count: 2)
    let p: ArenaSpan<Point> = points    // the same type: Point is FullyInhabited
    words.append("point \(p[1].x)")
}
print(words.joined(separator: ", "))
