// expect-error: conform to 'FullyInhabited'
import Terasering

enum Color: UInt8 { case red, green, blue }

func run() throws {
    let arena = try Arena(capacity: 16)
    let colors = try arena.allocate(Color.self, count: 4)   // rejected: the tag could be out of range
    _ = colors.count
}
try run()
