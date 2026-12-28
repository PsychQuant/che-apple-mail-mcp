import Foundation
import ReleaseTools

struct Stopped: Error, CustomStringConvertible { let description: String }

extension JSON {
    subscript(key: String) -> JSON { values(key).first ?? .null }
    var string: String? { if case .string(let value) = self { value } else { nil } }
    var int: Int? { if case .number(let value) = self { Int(value) } else { nil } }
    var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
    var keys: Set<String> { if case .object(let members) = self { Set(members.map(\.key)) } else { [] } }

    // A field that must be there. Without it, or with another type, the check stops: an empty list or a false in its
    // place would let a broken answer pass.
    func list(_ key: String) throws -> [JSON] { try need(key) { if case .array(let values) = $0 { values } else { nil } } }
    func text(_ key: String) throws -> String { try need(key, \.string) }
    func number(_ key: String) throws -> Int { try need(key, \.int) }
    func flag(_ key: String) throws -> Bool { try need(key, \.bool) }

    private func need<Value>(_ key: String, _ read: (JSON) -> Value?) throws -> Value {
        guard let value = read(self[key]) else { throw Stopped(description: "the answer has no proper field \"\(key)\"") }
        return value
    }
}

/// A server binary that is driven over MCP on its standard input and output.
final class Server {
    struct Answer {
        let isError: Bool
        let text: String
        /// The text as JSON; null when it is none, as an error message.
        let json: JSON
    }

    private let process = Process(), input = Pipe(), output = Pipe()
    private var rest = Data(), lastID = 0

    init(_ binary: String) throws {
        process.executableURL = URL(fileURLWithPath: binary)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        do {
            _ = try request("initialize", ["protocolVersion": "2024-11-05", "capabilities": [String: Any](),
                                           "clientInfo": ["name": "mail-log-check", "version": "1"]])
            try send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        } catch {
            stop()
            throw error
        }
    }

    /// The server ends with its input. It is killed when it does not.
    func stop() {
        try? input.fileHandleForWriting.close()
        let limit = Date(timeIntervalSinceNow: 5)
        while process.isRunning, Date() < limit { Thread.sleep(forTimeInterval: 0.05) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }

    private func send(_ message: [String: Any]) throws {
        try input.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: message) + Data("\n".utf8))
    }

    func request(_ method: String, _ parameters: [String: Any] = [:]) throws -> JSON {
        lastID += 1
        try send(["jsonrpc": "2.0", "method": method, "params": parameters, "id": lastID])
        while true {
            while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
                let message = try JSON(parsing: rest[..<end])
                rest = Data(rest[(end + 1)...])
                guard message["id"].int == lastID else { continue }
                guard message.keys.contains("result") else { throw Stopped(description: "the server refused \(method)") }
                return message["result"]
            }
            let more = output.fileHandleForReading.availableData
            guard !more.isEmpty else { throw Stopped(description: "the server closed its output") }
            rest += more
        }
    }

    func call(_ arguments: [String: Any]) throws -> Answer {
        let result = try request("tools/call", ["name": "get_mail_log_events", "arguments": arguments])
        let text = try result.list("content").map { try $0.text("text") }.joined()
        return Answer(isError: try result.keys.contains("isError") && result.flag("isError"), text: text, json: (try? JSON(parsing: text.utf8)) ?? .null)
    }
}
