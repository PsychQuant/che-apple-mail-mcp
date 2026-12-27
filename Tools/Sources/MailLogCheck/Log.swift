import Foundation
import MailLogRules

/// The unified log, read with `log show`.
enum Log {
    /// Hands over the events of Mail's connection log one by one: a day of them is more than 100 MB.
    static func read(from start: Date, to end: Date, _ body: (LogEvent) -> Void) throws {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = ["show", "--style", "ndjson", "--start", format.string(from: start), "--end", format.string(from: end),
                             "--predicate", #"subsystem IN {"com.apple.email","com.apple.mail"} AND category IN {"IMAPConnection"}"#]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        var rest = Data()
        while true {
            let more = output.fileHandleForReading.availableData
            rest += more
            var position = rest.startIndex
            while let end = rest[position...].firstIndex(of: UInt8(ascii: "\n")) {
                if let event = LogEvent(line: rest[position..<end]) { body(event) }
                position = end + 1
            }
            if more.isEmpty { break }
            rest = Data(rest[position...])
        }
        if let event = LogEvent(line: rest) { body(event) }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Stopped(description: "log show exited \(process.terminationStatus)") }
    }

    static func events(from start: Date, to end: Date) throws -> [LogEvent] {
        var events: [LogEvent] = []
        try read(from: start, to: end) { events.append($0) }
        return events
    }

    /// The whole second, in local time, as `log show` takes it.
    static let format = formatter("yyyy-MM-dd HH:mm:ss")
    /// The whole second, in local time, as the tool takes it.
    static let window = formatter("yyyy-MM-dd'T'HH:mm:ss'.000'xxx")
    static let windowMillisecond = formatter("yyyy-MM-dd'T'HH:mm:ss.SSSxxx")
    static let millisecond = formatter("yyyy-MM-dd HH:mm:ss.SSS")

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }
}
