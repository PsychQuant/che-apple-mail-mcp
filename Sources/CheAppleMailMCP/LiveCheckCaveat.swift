import Foundation

/// One subject of the live-check record docs/live-checks.csv (#816): a tool and the variant of it a run checks.
struct LiveCheckSubject: Hashable, Sendable {
    let tool: String
    let variant: String
}

/// The subjects the record must cover, from the registered routes and never from the record itself.
enum LiveCheckSubjects {
    /// One `default` subject per tool, except that each tool with a `transport` parameter has `mail` and `imap`,
    /// and create_draft also has its opt-in direct write.
    static var expected: [LiveCheckSubject] {
        MailToolRoute.allCases.flatMap { route in
            route.names.flatMap { tool -> [LiveCheckSubject] in
                guard route == .mailOrIMAP else { return [LiveCheckSubject(tool: tool, variant: "default")] }
                var subjects = [LiveCheckSubject(tool: tool, variant: "mail"), LiveCheckSubject(tool: tool, variant: "imap")]
                if tool == "create_draft" { subjects.append(LiveCheckSubject(tool: tool, variant: "direct-write")) }
                return subjects
            }
        }
    }
}

/// The caveat a tool carries in its registered description while a subject of it has a latest row in the
/// live-check record that is not `passed` (#816; the rule that was .claude/rules/deferred-live-verification.md).
/// The set is written here, never read from the record at run time; the guard test
/// (LiveCheckRecordGuardTests) checks that it matches docs/live-checks.csv.
enum LiveCheckCaveat {
    static let sentence =
        "Live check: a variant of this tool has no passed latest run in the record (docs/live-checks.csv in the repository)."

    /// Tools every subject of which has a `passed` latest row. Add a tool here in the commit that records the
    /// passed run of its last subject.
    static let toolsWithPassedLiveResult: Set<String> = ["get_mail_log_events"]

    static var caveatedTools: Set<String> {
        Set(MailToolRoute.allCases.flatMap(\.names)).subtracting(toolsWithPassedLiveResult)
    }

    static func describe(_ name: String, _ description: String?) -> String? {
        guard caveatedTools.contains(name) else { return description }
        return (description ?? "") + " " + sentence
    }
}
