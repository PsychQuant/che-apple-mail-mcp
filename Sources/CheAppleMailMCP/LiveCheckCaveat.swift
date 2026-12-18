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
