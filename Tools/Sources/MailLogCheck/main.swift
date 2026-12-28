import Foundation
import MailLogRules
import ReleaseTools

// Live check for get_mail_log_events (#465): drives a SIGNED server binary over MCP and compares it with the real unified
// log. Prints counts, times and static event templates only, never a composed log message.
//
//   swift run --package-path Tools MailLogCheck /path/to/signed/CheAppleMailMCP
//
// Needs a user of the admin group and takes several minutes. Every window comes from the current log: the busiest
// millisecond of IMAPConnection in the last 24 hours, and the minutes around it. When Mail was idle, the checks that need
// a window report SKIP and say why.

#if canImport(Darwin)
setvbuf(stdout, nil, _IOLBF, 0)   // each result shows at once, also in a file or a pipe
#endif

guard CommandLine.arguments.count == 2 else {
    print("usage: MailLogCheck /path/to/signed/CheAppleMailMCP")
    exit(2)
}

var allPassed = true
@MainActor func check(_ name: String, _ condition: Bool, _ detail: String = "") {
    allPassed = allPassed && condition
    print("\(condition ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : "  [\(detail)]")")
}

/// How often each value occurs, most often first.
func counts(_ values: [String]) -> String {
    Dictionary(grouping: values, by: { $0 }).mapValues(\.count).sorted { ($1.value, $0.key) < ($0.value, $1.key) }
        .map { "\($0.key): \($0.value)" }.joined(separator: ", ")
}

let server: Server
do { server = try Server(CommandLine.arguments[1]) } catch {
    print("could not start the server: \(error)")
    exit(2)
}

/// Text of the server, for printing: a name of the tool's own or a time. Anything else could be from a mail.
func printable(_ value: JSON) -> String {
    if let number = value.int { return "\(number)" }
    guard let text = value.string else { return value == .null ? "null" : "(no text)" }
    return text.wholeMatch(of: /[A-Za-z0-9_.:+\-]{1,60}/) != nil && !MailLogRules.holdsIdentifier(text) ? text : "(not printed)"
}

var retries = 0
/// A call that must succeed, with everything that holds for every such answer. `deadline_exceeded` is the tool saying
/// honestly that the log reader did not get past the cursor in 30 seconds, as when another `log show` loads the machine:
/// that one case is tried again, and counted.
@MainActor func events(_ arguments: [String: Any]) throws -> Server.Answer {
    var answer = try server.call(arguments)
    for _ in 0..<2 where !answer.isError && answer.json["status"].string == "unavailable" && answer.json["reason"].string == "deadline_exceeded" {
        retries += 1
        Thread.sleep(forTimeInterval: 2)
        answer = try server.call(arguments)
    }
    let json = answer.json
    guard !answer.isError, ["ok", "no_events_in_window"].contains(json["status"].string) else {
        throw Stopped(description: "unexpected status \(printable(json["status"])) \(printable(json["reason"]))")
    }
    let results = try json.list("results"), limit = arguments["limit"] as? Int ?? 200
    guard try json.number("returned") == results.count, results.count <= limit else {
        throw Stopped(description: "\(results.count) events, stated \(printable(json["returned"])), asked for at most \(limit)")
    }
    _ = try json.flag("truncated")
    guard json.keys.isSuperset(of: ["stopped_by", "accounts_seen"]) else { throw Stopped(description: "stopped_by or accounts_seen is missing") }
    if arguments["detail"] == nil {
        guard !MailLogRules.holdsIdentifier(answer.text) else { throw Stopped(description: "a brief answer holds an email, UUID or Message-ID shape") }
        guard results.allSatisfy(hasAlias) else { throw Stopped(description: "a brief answer names an account by something else than an alias") }
    }
    return answer
}

func hasAlias(_ event: JSON) -> Bool {
    event.keys.contains("account") && (event["account"] == .null || event["account"].string?.wholeMatch(of: /[A-Z]{1,3}/) != nil)
}

struct Window {
    let since, until: String
    init(_ since: String, _ until: String) { (self.since, self.until) = (since, until) }
    var arguments: [String: Any] { ["since": since, "until": until, "categories": ["IMAPConnection"]] }

    /// The seconds before and after a moment, with the raw events in them.
    static func around(_ moment: Date, _ seconds: TimeInterval) throws -> (Window, [LogEvent]) {
        let start = moment.addingTimeInterval(-seconds), end = moment.addingTimeInterval(seconds)
        let window = Window(Log.window.string(from: start), Log.window.string(from: end))
        let raw = try Log.events(from: start, to: end.addingTimeInterval(1))
        return (window, raw.filter { window.since <= $0.time && $0.time <= window.until })
    }
}

struct Paged {
    var events: [JSON] = []
    var pages = 0, capped = 0, largest = 0
    var isComplete = false
}

/// Follows the position cursor through a window to its end.
@MainActor func pageThrough(_ window: Window, _ options: [String: Any], most: Int) throws -> Paged {
    var paged = Paged(), since = window.since, offset = 0
    while paged.pages < most {
        paged.pages += 1
        var arguments = window.arguments.merging(options) { $1 }
        arguments["since"] = since
        if offset > 0 { arguments["offset"] = offset }
        let answer = try events(arguments), page = answer.json
        paged.events += try page.list("results")
        paged.capped += page["stopped_by"].string == "size_cap" ? 1 : 0
        paged.largest = max(paged.largest, answer.text.utf8.count)
        guard try page.flag("truncated") else { paged.isComplete = true; break }
        let next = (try page.text("next_start"), try page.number("next_offset"))
        guard next.1 >= 0 else { throw Stopped(description: "next_offset is negative") }
        if next == (since, offset) { break }   // it stands still
        (since, offset) = next
    }
    return paged
}

func isReceipt(_ event: JSON) -> Bool { event["kind"].string == "known" && event["event"].string == "imap.append_uid_received" }

/// A known event and a withheld template do not repeat the template of the log.
func agrees(_ event: JSON, _ raw: LogEvent) -> Bool {
    event["time"].string == raw.time && (event["kind"].string == "known"
        || event["event"].string == "<template withheld>" || event["event"].string.map { sameBytes($0, raw.formatString ?? "") } ?? false)
}

/// The same event. Not the alias of its account: aliases are given out anew in every answer.
func isSame(_ event: JSON, _ other: JSON) -> Bool {
    ["time", "event", "args", "activity"].allSatisfy { event[$0] != .null && event[$0] == other[$0] }
}

@MainActor func checkTheTool() throws {
    let tools = try server.request("tools/list").list("tools")
    let tool = tools.first { $0["name"].string == "get_mail_log_events" }
    check("tools/list contains get_mail_log_events", tool != nil, "\(tools.count) tools")
    let length = tool?["description"].string?.unicodeScalars.count ?? 0
    // Claude Code cuts it there when the tool is not loaded through tool search (https://code.claude.com/docs/en/mcp).
    check("tool description fits the 4,096-character host limit", (1...4_096).contains(length), "\(length) chars")
}

@MainActor func checkTheDefaultCall() throws {
    let start = ContinuousClock.now
    let answer = try events([:]), results = try answer.json.list("results"), size = answer.text.utf8.count
    let seconds = String(format: "%.1f s", (ContinuousClock.now - start) / .seconds(1))
    check("default call: status ok or empty, within the 64 KiB cap", size <= 65_536,
          "returned=\(results.count) stopped_by=\(printable(answer.json["stopped_by"])) \(seconds) bytes=\(size)")
    check("brief: no email / UUID / Message-ID shape anywhere in the bytes sent", true)   // `events` stops at one, in every brief answer
    check("brief: every event has exactly the documented 8 fields", results.allSatisfy {
        $0.keys == ["time", "subsystem", "category", "event", "kind", "args", "activity", "account"]
    })
    check("brief: accounts are aliases", true)   // the same
    check("brief: args hold only integers or null", try results.allSatisfy { try $0.list("args").allSatisfy { $0 == .null || $0.int != nil } })
    print("     kinds: \(counts(results.map { printable($0["kind"]) })) | categories: \(counts(results.map { printable($0["category"]) }))")
    let since = printable(answer.json["window"]["start"])
    check("window and coverage reported with offsets",
          since.contains(/(?:[+-][0-9]{2}:[0-9]{2}|Z)$/) && answer.json["coverage"]["source"].string == "log show --style ndjson", since)
}

@MainActor func checkTheBusiestMoment(_ perMillisecond: [String: Int]) throws {
    guard let (busiest, count) = perMillisecond.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }),
          let burst = Log.millisecond.date(from: busiest) else {
        print("SKIP paging, equivalence, size cap and one-millisecond window: no IMAPConnection event in the last 24 hours")
        return
    }
    print("     discovered: busiest millisecond \(busiest.dropFirst(11)) with \(count) IMAPConnection events")

    // Two references for paging. The raw log gives times, templates and activity ids; a page-through at limit 1000 gives
    // the tool's full tuples. One unpaged call is none: a busy slice exceeds the 64 KiB cap.
    let (slice, raw) = try Window.around(burst, 1)
    let reference = try pageThrough(slice, ["limit": 1_000], most: 2_000)
    check("paging reference (limit 1000) equals raw log show: times, templates, activity ids, order",
          reference.isComplete && reference.events.count == raw.count && zip(reference.events, raw).allSatisfy {
              agrees($0, $1) && $0["activity"] == .number("\($1.activityIdentifier ?? 0)")
          }, "pages=\(reference.pages) events=\(reference.events.count)/\(raw.count) (raw log show)")
    // Every page runs `log show` for seconds, so one event a page is asked only for the busiest millisecond and the 10
    // around it on each side; the larger pages go through the whole slice.
    let near = Window(oneMillisecond(burst.addingTimeInterval(-0.010)).since, min(oneMillisecond(burst.addingTimeInterval(0.010)).since, slice.until))
    for (limit, window) in [(1, near), (3, slice), (15, slice)] {
        let paged = try pageThrough(window, ["limit": limit], most: 2_000)
        let expected = reference.events.filter { window.since <= $0["time"].string ?? "" && $0["time"].string ?? "" <= window.until }
        check("paging limit=\(limit) through the burst: terminates, every event exactly once, identical to the reference (args included)",
              paged.isComplete && paged.events.count == expected.count && zip(paged.events, expected).allSatisfy(isSame) && expected.count >= count, "pages=\(paged.pages) events=\(paged.events.count)/\(expected.count)")
    }

    let (minutes, rawMinutes) = try Window.around(burst, 240)
    let brief = try events(minutes.arguments.merging(["limit": 1_000]) { $1 }).json, shown = try brief.list("results")
    let isTruncated = try brief.flag("truncated")
    check("equivalence: brief events equal raw log show: ms timestamps, templates, order",
          !shown.isEmpty && zip(shown, rawMinutes).allSatisfy(agrees) && (isTruncated ? shown.count <= rawMinutes.count : shown.count == rawMinutes.count),
          "raw=\(rawMinutes.count) tool=\(shown.count) truncated=\(isTruncated)")

    let (detailed, rawDetailed) = try Window.around(burst, 120)
    let paged = try pageThrough(detailed, ["detail": "detailed", "limit": 1_000], most: 1_000)
    let long = rawDetailed.filter { ($0.eventMessage ?? "").utf8.count > MailLogRules.longestMessage }.count
    let areShown = paged.events.count == rawDetailed.count && zip(paged.events, rawDetailed).allSatisfy { event, raw in
        let message = raw.eventMessage ?? ""
        return event["time"].string == raw.time && event["message"].string.map { sameBytes($0, MailLogRules.shown(message)) } ?? false
            && (message.utf8.count > MailLogRules.longestMessage ? [.bool(true)] : [.bool(false), .null]).contains(event["message_truncated"])
    }
    check("size_cap paging in detailed mode: every event exactly once, messages follow the cut rule, no stall, every page within the cap",
          paged.isComplete && areShown && paged.largest <= 65_536,
          "raw=\(rawDetailed.count) paged=\(paged.events.count) pages=\(paged.pages) size_cap_pages=\(paged.capped) long_messages=\(long) max_bytes=\(paged.largest)")

    // `log show` itself returns nothing for --start T --end T.
    guard let (whole, expected) = perMillisecond.filter({ $0.key.hasSuffix(".000") }).max(by: { $0.value < $1.value }) else {
        print("SKIP one-millisecond window on a whole second: no IMAPConnection event at .000 in the last 24 hours")
        return
    }
    guard let moment = Log.millisecond.date(from: whole) else { throw Stopped(description: "not a time: \(whole)") }
    let second = try pageThrough(oneMillisecond(moment), ["limit": 1_000], most: 100)
    check("one-millisecond window on a whole second returns that millisecond's events",
          second.isComplete && second.events.count == expected, "\(whole.dropFirst(11)): raw \(expected), tool \(second.events.count)")
}

@MainActor func oneMillisecond(_ moment: Date) -> Window {
    let time = Log.windowMillisecond.string(from: moment)
    return Window(time, time)
}

/// Every line that CONTAINS "APPENDUID" is a receipt by the rule's own description, or not one; per millisecond the tool
/// must report exactly as many receipts as there are.
@MainActor func checkTheReceipts(_ lines: [(millisecond: String, isReceipt: Bool)]) throws {
    guard !lines.isEmpty else {
        print("SKIP receipt census: no line containing APPENDUID in the last 48 h (Mail uploaded no draft)")
        return
    }
    var wrong = 0
    for (stamp, lines) in Dictionary(grouping: lines, by: \.millisecond) {
        guard let moment = Log.millisecond.date(from: stamp) else { throw Stopped(description: "not a time: \(stamp)") }
        let paged = try pageThrough(oneMillisecond(moment), ["limit": 1_000], most: 100)
        wrong += paged.isComplete && paged.events.filter(isReceipt).count == lines.filter(\.isReceipt).count ? 0 : 1
    }
    let receipts = lines.filter(\.isReceipt).count
    check("receipt census: per millisecond, the tool reports exactly the receipt-shaped lines as receipts (no miss, no false receipt)",
          wrong == 0, "\(receipts) receipt-shaped, \(lines.count - receipts) other APPENDUID lines, \(wrong) milliseconds wrong (last 48 h)")
}

@MainActor func checkDetailedAndRefusals() throws {
    let answer = try events(["detail": "detailed", "limit": 5, "redact_identifiers": true, "categories": ["IMAPSyncActivity"]]).json
    let results = try answer.list("results")
    check("detailed: flagged sensitive with the do-not-paste notice",
          answer["contains_sensitive"].bool == true && answer["notice"].string?.contains("public issues") == true)
    check("detailed+redact: raw message present, redaction declared best-effort",
          results.allSatisfy { $0.keys.isSuperset(of: ["message", "process"]) } && answer["redaction"]["note"].string?.contains("best-effort") == true)
    check("detailed+redact: no email-shaped string survives in the messages",
          !MailLogRules.holdsEmail(try results.map { try $0.text("message") }.joined(separator: " ")))
    let naive = try server.call(["since": "2026-10-02 12:40:00"])
    check("naive timestamp refused naming the format", naive.isError && naive.text.contains("ISO 8601") && naive.text.contains("offset"))
    let brief = try server.call(["contains": "x"])
    check("contains refused in brief", brief.isError && brief.text.contains("detailed"))
    let old = try events(["since": "2026-10-01T20:00:00+08:00", "until": "2026-10-01T20:10:00+08:00"]).json
    check("old window: no_events_in_window with the absence notice",
          old["status"].string == "no_events_in_window" && old["notice"].string?.contains("does not establish") == true,
          "returned=\(printable(old["returned"]))")
}

do {
    defer { server.stop() }
    try checkTheTool()
    try checkTheDefaultCall()
    try checkDetailedAndRefusals()

    // One pass over 48 hours for both: the busiest millisecond of the last 24, and every line about an upload.
    let now = Date(), day = Log.format.string(from: now.addingTimeInterval(-86_400)), recent = Log.format.string(from: now.addingTimeInterval(-180))
    var perMillisecond: [String: Int] = [:], uploads: [(millisecond: String, isReceipt: Bool)] = []
    print("     reading 48 hours of the log, which takes minutes")
    try Log.read(from: now.addingTimeInterval(-2 * 86_400), to: now) { event in
        if day <= event.millisecond, event.millisecond <= recent { perMillisecond[event.millisecond, default: 0] += 1 }
        if let message = event.eventMessage, message.contains("APPENDUID") { uploads.append((event.millisecond, MailLogRules.isReceipt(message))) }
    }
    try checkTheBusiestMoment(perMillisecond)
    try checkTheReceipts(uploads)
} catch {
    check("the check ran to its end", false, "\(error)")
}
if retries > 0 { print("     note: \(retries) call(s) retried after deadline_exceeded") }
print(allPassed ? "\nALL PASS" : "\nSOME CHECKS FAILED")
exit(allPassed ? 0 : 1)
