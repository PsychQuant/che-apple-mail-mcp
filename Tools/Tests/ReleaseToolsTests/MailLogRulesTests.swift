import Foundation
import Testing
import MailLogRules

struct MailLogRulesTests {
    @Test func `An event of log show`() throws {
        let line = #"{"timestamp":"2026-10-02 12:42:26.478123+0800","formatString":"a %d","activityIdentifier":7,"eventMessage":"a 1","source":null}"#
        let event = try #require(LogEvent(line: Data(line.utf8)))
        #expect(event.time == "2026-10-02T12:42:26.478+08:00")
        #expect(event.millisecond == "2026-10-02 12:42:26.478")
        #expect(event.formatString == "a %d" && event.activityIdentifier == 7 && event.eventMessage == "a 1")
        for other in ["", "Timestamp", #"{"count":12,"finished":1}"#, #"{"timestamp":"2026-10-02 12:42:26.478123+0800"}"#] {
            #expect(LogEvent(line: Data(other.utf8)) == nil, "\(other)")
        }
    }

    @Test(arguments: [
        ("from user@example.test now", true), ("<abc@def>", true), ("id 0F8FAD5B-D9CB-469F-A165-70867728950E.", true),
        ("x0F8FAD5B-D9CB-469F-A165-70867728950E", false), ("\u{345}0F8FAD5B-D9CB-469F-A165-70867728950E", true), ("<%{public}@@%{public}@>", false), ("%@@%@.com", false),
        ("%{mailbox}@: %lld of %.2f%%", false), ("a @ b", false), ("user@host", false), ("", false)
    ])
    func `Shapes of identifiers`(_ text: String, _ expected: Bool) {
        #expect(MailLogRules.holdsIdentifier(text) == expected)
    }

    @Test func `The cut of a long message`() {
        let most = MailLogRules.longestMessage
        func filled(_ count: Int) -> String { String(repeating: "a", count: count) }
        #expect(MailLogRules.shown(filled(most)) == filled(most))
        #expect(MailLogRules.shown(filled(most + 1)) == "")   // no safe place to cut
        #expect(MailLogRules.shown("one two\(filled(most))") == "one ")
        #expect(MailLogRules.shown("\(filled(10))<x>\(filled(most))") == "\(filled(10))<x>")
        #expect(MailLogRules.shown("\(filled(10))<\(filled(most))") == filled(10))
        #expect(MailLogRules.shown("\(filled(most)) b") == filled(most))         // the space is just behind the limit
        #expect(MailLogRules.shown("\(filled(most - 1))中 b") == "")               // a character that does not fit
        #expect(MailLogRules.shown("a\u{200B}\(filled(most))") == "")              // no white space
        #expect(MailLogRules.shown("a\r\n\(filled(most))") == "a\r\n")
    }

    @Test(arguments: [
        ("Read: 12.34 OK [APPENDUID (1,2)]", true), ("Read: 5 OK [APPENDUID ( 1 , 2, 3 )]\r\n", true), ("Read: 1 OK [APPENDUID (1,\u{1C}2)]", true),
        ("[imap.example.test] <0x1:[Mailbox name=a]> Read: 1.2 OK [APPENDUID (1,2)]", true),
        ("Read: 1.2 OK [APPENDUID (1,2)] done", false), ("Read: * OK [APPENDUID (1,2)]", false), ("Read: 1..2 OK [APPENDUID (1,2)]", false),
        ("Read: 12345678901234567 OK [APPENDUID (1,2)]", false), ("Read: 1 OK [APPENDUID (1)]", false),
        ("Wrote: 1 OK [APPENDUID (1,2)]", false), ("x Read: 1 OK [APPENDUID (1,2)]", false),
        ("[a\nb] <c]> Read: 1 OK [APPENDUID (1,2)]", false), ("[a] <b> Read: 1 OK [APPENDUID (1,2)]", false), ("", false)
    ])
    func `Receipts`(_ message: String, _ expected: Bool) {
        #expect(MailLogRules.isReceipt(message) == expected)
    }
}
