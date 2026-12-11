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

func loadVectors(_ suite: String, file: StaticString = #filePath) throws -> [VectorCase] {
    let root = URL(fileURLWithPath: "\(file)")
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: root.appendingPathComponent("vectors/\(suite).json"))
    guard let top = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          top["suite"] as? String == suite,
          let cases = top["cases"] as? [[String: Any]]
    else { throw VectorLoadError(message: "bad file \(suite).json") }

    func int(_ x: Any?) -> Int? { (x as? NSNumber)?.intValue }
    func pair(_ x: Any?) -> (index: Int, generation: Int)? {
        guard let o = x as? [String: Any], let i = int(o["index"]), let g = int(o["generation"]) else { return nil }
        return (i, g)
    }

    return try cases.map { c in
        guard let name = c["name"] as? String, let capacity = int(c["capacity"]) else {
            throw VectorLoadError(message: "case without name or capacity")
        }
        var ops: [VectorOp] = []
        for o in (c["ops"] as? [[String: Any]]) ?? [] {
            guard let opName = o["op"] as? String, let e = o["expect"] as? [String: Any] else {
                throw VectorLoadError(message: "\(name): bad op")
            }
            var op = VectorOp(op: opName)
            op.size = int(o["size"]) ?? 0
            op.align = int(o["align"]) ?? 0
            op.value = int(o["value"]) ?? 0
            op.handleName = o["handle"] as? String
            op.handleLiteral = pair(o["handle"])
            op.bindAs = o["as"] as? String
            op.expectedError = e["error"] as? String
            op.expectedOffset = int(e["offset"])
            op.expectedValue = int(e["value"])
            op.expectedOK = (e["ok"] as? Bool) == true
            op.expectedHandle = pair(e["handle"])
            ops.append(op)
        }
        return VectorCase(name: name, capacity: capacity, createError: c["create_error"] as? String, ops: ops)
    }
}
