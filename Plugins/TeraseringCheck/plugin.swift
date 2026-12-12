// `swift package terasering-check`: fails when a Swift file of this package imports Terasering with
// `@preconcurrency`. Such an import turns the compiler's refusal to share an Arena or a Pool between threads into a
// warning or nothing, and the library cannot see it (docs/SAFETY.md, "Conditions for the guarantees"). Run it in CI.
// This plugin runs on the build machine only; the library target itself still has no dependencies and does not
// import Foundation.
import Foundation
import PackagePlugin

@main struct TeraseringCheck: CommandPlugin {
    struct Found: Error, CustomStringConvertible {
        let count: Int
        var description: String {
            "terasering-check: \(count) `@preconcurrency import Terasering` found; remove the attribute (see docs/SAFETY.md)"
        }
    }

    func performCommand(context: PluginContext, arguments: [String]) async throws {
        // `@preconcurrency`, then on the same line an import of Terasering, with or without an access level
        // (`public import`) or a declaration kind (`import struct Terasering.Arena`).
        // The word boundaries are written out: Swift's `\b` follows Unicode word rules, under which
        // "Terasering.Arena" is one word.
        let pattern = try Regex(
            #"@preconcurrency(?![A-Za-z0-9_])(?:.*[^A-Za-z0-9_])?import\s+(?:(?:struct|class|enum|protocol|typealias|func|var|let)\s+)?Terasering(?![A-Za-z0-9_])"#)
        var files = 0
        var found = 0
        for target in context.package.targets {
            guard let module = target as? SourceModuleTarget else { continue }
            for file in module.sourceFiles(withSuffix: "swift") {
                files += 1
                let text = try String(contentsOf: file.url, encoding: .utf8)
                var lineNumber = 0
                for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                    lineNumber += 1
                    let code = line.drop(while: { $0 == " " || $0 == "\t" })
                    if code.hasPrefix("//") { continue }
                    if code.contains(pattern) {
                        found += 1
                        // The location is also in the text: `swift package` prints only the message.
                        Diagnostics.error("\(file.url.path):\(lineNumber): error: `@preconcurrency import Terasering` turns off the thread checks that keep an Arena or a Pool safe",
                                          file: file.url.path, line: lineNumber)
                    }
                }
            }
        }
        if found > 0 { throw Found(count: found) }
        print("terasering-check: PASS (\(files) Swift files, no `@preconcurrency import Terasering`)")
    }
}
