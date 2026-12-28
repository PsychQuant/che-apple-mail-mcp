import Foundation

/// One event of `log show --style ndjson`.
public struct LogEvent: Decodable, Sendable {
    /// As the log writes it: `2026-10-02 12:42:26.478123+0800`.
    public let timestamp: String
    /// Missing in the lines that are not log messages, such as the summary at the end.
    public let formatString: String?
    public let activityIdentifier: UInt64?
    public let eventMessage: String?

    /// Without the part below a millisecond and the offset.
    public var millisecond: String { String(timestamp.prefix(23)) }

    /// As `get_mail_log_events` writes it: `2026-10-02T12:42:26.478+08:00`.
    public var time: String {
        let offset = timestamp.suffix(5)
        return "\(timestamp.prefix(10))T\(timestamp.dropFirst(11).prefix(12))\(offset.prefix(3)):\(offset.suffix(2))"
    }

    public init(timestamp: String, formatString: String?, activityIdentifier: UInt64? = nil, eventMessage: String? = nil) {
        (self.timestamp, self.formatString) = (timestamp, formatString)
        (self.activityIdentifier, self.eventMessage) = (activityIdentifier, eventMessage)
    }

    /// Nil for a line that is no event.
    public init?(line: some DataProtocol) {
        guard let event = try? JSONDecoder().decode(LogEvent.self, from: Data(line)), event.formatString != nil else { return nil }
        self = event
    }
}
