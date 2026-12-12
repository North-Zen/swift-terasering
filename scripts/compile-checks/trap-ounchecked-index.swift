// expect: compile
// run-traps: read past the span
// build-flags: -Xswiftc -Ounchecked
// An index past the end of an ArenaSpan, in a build with -Ounchecked for every module. The subscript's index check
// must still stop the program (before 0.5.0 it was a precondition, which -Ounchecked removes).
import Terasering

@inline(never) func index(_ n: Int) -> Int { n }   // keeps the index unknown to the optimizer

var arena = try Arena(capacity: 64)
do {
    let span = try arena.allocate(UInt8.self, count: 8)
    print("read past the span: \(span[index(8)])")
}
