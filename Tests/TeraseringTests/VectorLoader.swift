import Foundation

// Loads vectors/*.json into plain Swift values. This file imports Foundation and the test file does not,
// so that the tests never import Foundation and Testing together.

struct VectorOp {
    var op: String
    var size = 0, align = 0, value = 0
    var handleName: String? = nil
    var handleLiteral: (index: Int, generation: Int)? = nil
    var bindAs: String? = nil
    // expectations
    var expectedError: String? = nil
    var expectedOffset: Int? = nil
    var expectedValue: Int? = nil
    var expectedOK = false
    var expectedHandle: (index: Int, generation: Int)? = nil
}

struct VectorCase {
    var name: String
    var capacity: Int
    var createError: String?
    var ops: [VectorOp]
}

struct VectorLoadError: Error { var message: String }

/// Loads one suite. Unknown keys are ignored, as SPEC 7.1 requires. Everything else is strict, so that a mistyped
/// vector fails instead of passing vacuously: a missing required field (a typo such as `sise` leaves `size` missing),
/// an expectation with none of the known keys, a case with both `create_error` and `ops` or with neither, and numbers
/// that are not exact integers of this platform's `Int` are errors (SPEC 7.1 lets a port skip a case whose numbers do
/// not fit, but it must say so; this loader stops instead).
func loadVectors(_ suite: String, file: StaticString = #filePath) throws -> [VectorCase] {
    let root = URL(fileURLWithPath: "\(file)")
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: root.appendingPathComponent("vectors/\(suite).json"))
    guard let top = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          top["suite"] as? String == suite,
          let cases = top["cases"] as? [[String: Any]]
    else { throw VectorLoadError(message: "bad file \(suite).json") }

    func fail(_ m: String) -> VectorLoadError { VectorLoadError(message: "\(suite).json: \(m)") }
    func int(_ x: Any?, _ what: String) throws -> Int? {
        guard let x else { return nil }
        guard let n = x as? NSNumber else { throw fail("\(what) is not a number") }
        let wide = n.int64Value
        guard Double(wide) == n.doubleValue || wide == Int64.max, let v = Int(exactly: wide) else {
            throw fail("\(what) = \(n) is not an exact integer that fits in Int on this platform")
        }
        return v
    }
    func pair(_ x: Any?, _ what: String) throws -> (index: Int, generation: Int)? {
        guard let o = x as? [String: Any] else { return nil }
        guard let i = try int(o["index"], what), let g = try int(o["generation"], what)
        else { throw fail("\(what) must have exactly index and generation") }
        return (i, g)
    }
    func checkKeys(_ d: [String: Any], required: Set<String>, _ what: String) throws {
        if let missing = required.subtracting(d.keys).sorted().first { throw fail("\(what): missing \(missing)") }
    }
    let opFields: [String: Set<String>] = suite == "arena"
        ? ["alloc": ["size", "align"], "reset": [], "used": []]
        : ["allocate": ["value"], "free": ["handle"], "get": ["handle"], "set": ["handle", "value"], "count": [], "reset": []]

    return try cases.map { c in
        try checkKeys(c, required: ["name", "capacity"], "case")
        guard let name = c["name"] as? String, let capacity = try int(c["capacity"], "capacity") else {
            throw fail("case without name or capacity")
        }
        let createError = c["create_error"] as? String
        let rawOps = c["ops"] as? [[String: Any]]
        if createError != nil && c["ops"] != nil { throw fail("\(name): create_error and ops together") }
        if createError == nil && (rawOps?.isEmpty ?? true) { throw fail("\(name): no ops") }
        var ops: [VectorOp] = []
        for (n, o) in (rawOps ?? []).enumerated() {
            let what = "\(name) op \(n)"
            guard let opName = o["op"] as? String, let fields = opFields[opName], let e = o["expect"] as? [String: Any] else {
                throw fail("\(what): bad op")
            }
            try checkKeys(o, required: fields.union(["op", "expect"]), what)
            if Set(e.keys).isDisjoint(with: ["error", "offset", "value", "ok", "handle"]) { throw fail("\(what): expect has no known key") }
            var op = VectorOp(op: opName)
            op.size = try int(o["size"], "\(what) size") ?? 0
            op.align = try int(o["align"], "\(what) align") ?? 0
            op.value = try int(o["value"], "\(what) value") ?? 0
            op.handleName = o["handle"] as? String
            op.handleLiteral = try pair(o["handle"], "\(what) handle")
            if o["handle"] != nil && op.handleName == nil && op.handleLiteral == nil { throw fail("\(what): bad handle") }
            op.bindAs = o["as"] as? String
            op.expectedError = e["error"] as? String
            op.expectedOffset = try int(e["offset"], "\(what) offset")
            op.expectedValue = try int(e["value"], "\(what) value")
            if let ok = e["ok"] { guard let b = ok as? Bool, b else { throw fail("\(what): ok must be true") }; op.expectedOK = true }
            op.expectedHandle = try pair(e["handle"], "\(what) expected handle")
            ops.append(op)
        }
        return VectorCase(name: name, capacity: capacity, createError: createError, ops: ops)
    }
}
