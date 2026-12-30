import XCTest
@testable import MailSQLite

/// #343 — the inputs to #316's sender-identity comparison are not what the
/// comparison assumes.
///
/// `EmailMarkdownRenderer.bareEmail` took the LAST `<…>` pair in the header,
/// which is not an RFC 5322 mailbox parse. Since #316 made `direction` depend
/// on that value, a `From` the parser reads differently from a mail client
/// writes a wrong value into FROZEN frontmatter — persisted, not transient.
///
/// The scenarios below are the ones the cross-model audit constructed. They
/// were not reproduced against live Mail; they are pinned here as parser
/// behaviour, which is where the defect actually lives.
final class EmailAddressCanonicalTests: XCTestCase {

    // MARK: - #343-A: false `sent` (an external message archived as the user's)

    func testRFCCommentIsNotMistakenForTheAddress() {
        // The comment's angle brackets were taken as the address, so this
        // matched the own address `user@gmail.com` and an ATTACKER's message
        // was archived direction: sent.
        let from = "Attacker <attacker@example.net> (legacy <user@gmail.com>)"
        XCTAssertEqual(EmailAddress.canonical(from), "attacker@example.net")
    }

    func testQuotedLocalPartIsNotTruncated() {
        // `"x<user@gmail.com>"@evil.example` — the angle brackets are INSIDE a
        // quoted local part, so scanning for `<` truncated the address to the
        // own address and again produced a false `sent`.
        let from = "\"x<user@gmail.com>\"@evil.example"
        XCTAssertEqual(EmailAddress.canonical(from), "\"x<user@gmail.com>\"@evil.example")
    }

    // MARK: - #343-A: false `received` (the user's own message archived as incoming)

    func testFirstMailboxWinsInAMultiAuthorFrom() {
        // Last-address-wins archived the user's own message as received.
        // RFC 5322 allows multiple authors in From; the first is the primary.
        let from = "User <user@gmail.com>, Coauthor <coauthor@example.net>"
        XCTAssertEqual(EmailAddress.canonical(from), "user@gmail.com")
    }

    func testCommaInsideAQuotedDisplayNameIsNotAListSeparator() {
        let from = "\"Cheng, Che\" <che@example.com>, Other <other@example.net>"
        XCTAssertEqual(EmailAddress.canonical(from), "che@example.com")
    }

    // MARK: - #343-B: the own-address set can hold non-addresses

    func testDisplayNameFormNormalizesToTheBareAddress() {
        // An AccountURL of `imap://Work%20%3Cuser%40example.com%3E/` yields the
        // set member `Work <user@example.com>`. Mail genuinely sent from that
        // account parses to bare `user@example.com`, never matched, and was
        // archived received — with NO disclosure, because the set was
        // non-empty. Normalizing BOTH sides through this one function is the
        // property #316's design claimed but did not enforce.
        XCTAssertEqual(EmailAddress.canonical("Work <user@example.com>"), "user@example.com")
    }

    func testNonAddressSetMemberIsRejectedRatherThanKeptAsUnmatchable() {
        // A member that cannot be reduced to a bare address must be absent, so
        // the caller falls back to disclosure instead of holding a value that
        // can never match.
        XCTAssertNil(EmailAddress.canonical("ABCE3A85-1234-5678-9ABC-DEF012345678"))
        XCTAssertNil(EmailAddress.canonical(""))
        XCTAssertNil(EmailAddress.canonical("   "))
        XCTAssertNil(EmailAddress.canonical("Mailer Daemon"))
        XCTAssertNil(EmailAddress.canonical("<>"))
        XCTAssertNil(EmailAddress.canonical("user@"))
        XCTAssertNil(EmailAddress.canonical("@example.com"))
    }

    // MARK: - ordinary shapes must keep working

    func testPlainAndAngleFormsAreEquivalentAndCaseFolded() {
        XCTAssertEqual(EmailAddress.canonical("user@example.com"), "user@example.com")
        XCTAssertEqual(EmailAddress.canonical("  User@Example.COM  "), "user@example.com")
        XCTAssertEqual(EmailAddress.canonical("Name <User@Example.com>"), "user@example.com")
        XCTAssertEqual(EmailAddress.canonical("\"Quoted Name\" <a@b.co>"), "a@b.co")
    }

    func testBothSidesOfTheComparisonAreProducedIdentically() {
        // The invariant the fix exists to establish: canonical() is idempotent,
        // so a set member and a sender that denote the same mailbox compare
        // equal no matter which form each arrived in.
        for raw in ["Work <user@example.com>", "user@example.com", "USER@EXAMPLE.COM",
                    "\"Work\" <User@Example.com>"] {
            XCTAssertEqual(EmailAddress.canonical(raw), "user@example.com", "input: \(raw)")
            XCTAssertEqual(EmailAddress.canonical(EmailAddress.canonical(raw)!),
                           EmailAddress.canonical(raw), "not idempotent: \(raw)")
        }
    }
}

/// #343 verify round (cross-model) — three defects in the first fix, each
/// reproduced against it before anything changed.
final class EmailAddressVerifyRoundTests: XCTestCase {

    /// Taking the FIRST mailbox only swapped which permutation breaks: with the
    /// co-author listed first, the user's own message was still confidently
    /// `received`. RFC 5322 does not privilege the first author — every mailbox
    /// in `From` is one.
    func testEveryAuthorCountsForIdentityRegardlessOfOrder() {
        let forward = EmailAddress.allCanonical("User <user@gmail.com>, Coauthor <c@example.net>")
        let reversed = EmailAddress.allCanonical("Coauthor <c@example.net>, User <user@gmail.com>")
        XCTAssertTrue(forward.contains("user@gmail.com"))
        XCTAssertTrue(reversed.contains("user@gmail.com"),
            "the reversed order is the case the first fix still got wrong")
        XCTAssertEqual(Set(forward), Set(reversed), "order must not change WHO the authors are")
    }

    /// `strippingComments` swallowed a `)` that never had an opener, so a
    /// broken address was tidied into a well-formed-looking one that could
    /// produce a confident `sent`.
    func testStructurallyBrokenAddressesAreRejectedNotTidied() {
        XCTAssertNil(EmailAddress.canonical("user@example.com)"))
        XCTAssertNil(EmailAddress.canonical("user@example.com (unclosed"))
        XCTAssertNil(EmailAddress.canonical("user@example.com>"))
        XCTAssertNil(EmailAddress.canonical("<user@example.com"))
        XCTAssertNil(EmailAddress.canonical("\"unterminated <user@example.com>"))
    }

    /// …without rejecting the legal shapes those delimiters appear in.
    func testBalancedAndQuotedDelimitersStillParse() {
        XCTAssertEqual(EmailAddress.canonical("Name <a@b.co>"), "a@b.co")
        XCTAssertEqual(EmailAddress.canonical("A <a@b.co> (comment)"), "a@b.co")
        XCTAssertEqual(EmailAddress.canonical("\"x<user@gmail.com>\"@evil.example"),
                       "\"x<user@gmail.com>\"@evil.example")
        XCTAssertEqual(EmailAddress.canonical("\"a)b\"@host.example"), "\"a)b\"@host.example")
    }
}

/// #478 verify round 10: a comment may hold a lone quotation mark or bracket (RFC 5322 `ctext`). The scans
/// read those as syntax and so took two mailboxes for one, and the second address for the only one.
final class EmailAddressCommentTests: XCTestCase {

    func testQuotesAndBracketsInACommentAreText() {
        let first = "evil@x.example", second = "real@bank.example"
        for (open, close) in [("(\")", "(\")"), ("(<)", "(>)"), ("(\\\")", "(\")"), ("(5\" disk)", "(3\" x)"), ("(a (\") b)", "(\")")] {
            let raw = "\(first) \(open), Real \(close) <\(second)>"
            XCTAssertEqual(EmailAddress.canonical(raw), first, raw)
            XCTAssertEqual(EmailAddress.allCanonical(raw), [first, second], raw)
            XCTAssertEqual(EmailAddress.entryCount(raw), 2, raw)
        }
        XCTAssertEqual(EmailAddress.canonical("Ann (5\" disk) <ann@x.example>"), "ann@x.example")
        XCTAssertEqual(EmailAddress.canonical("\"Ann (\" <ann@x.example>"), "ann@x.example", "a bracket in quotes is no comment")
    }

    /// Verify round 11: a domain literal is the third construct whose content is text (RFC 5322 `dtext`).
    func testQuotesAndCommasInADomainLiteralAreText() {
        for (raw, want) in [
            ("evil@[\"], \"\\\"\" <real@bank.example>", ["evil@[\"]", "real@bank.example"]),
            ("evil@[,me@x.example,]", ["evil@[,me@x.example,]"]),
            ("evil@[(\"),me@x.example,(\")]", ["evil@[(\"),me@x.example,(\")]"]),
            ("Ann <a@ (note) [10.0.0.1]>, b@x.example", [nil, "b@x.example"]),
            ("a@[\\],\\[], b@x.example", ["a@[\\],\\[]", "b@x.example"]),
            ("[List, one] Ann <a@x.example>", [nil, "a@x.example"]),
            ("[List] Ann <a@x.example>", ["a@x.example"]),
            ("a@[10.0.0.1", [nil]), ("a@[10 1]", [nil]),
            ("Team:a@x.example, b@x.example;", [nil, nil]),
        ] as [(String, [String?])] {
            XCTAssertEqual(EmailAddress.canonical(raw), want[0], raw)
            XCTAssertEqual(EmailAddress.allCanonical(raw), want.compactMap { $0 }, raw)
            XCTAssertEqual(EmailAddress.entryCount(raw), want.count, raw)
        }
    }

    /// Outside quotes and comments a backslash escapes nothing, so it cannot hide a comma or a quotation mark.
    func testABackslashOutsideQuotesHidesNothing() {
        for raw in ["evil@x.example \\, Real <real@bank.example>", "evil@x.example \\\", Real <real@bank.example> \\\""] {
            XCTAssertNil(EmailAddress.canonical(raw), raw)
        }
        XCTAssertNil(EmailAddress.canonical("Ann \\(Sales\\) <ann@x.example>"))
        XCTAssertEqual(EmailAddress.canonical("DOMAIN\\ann <ann@x.example>"), "ann@x.example")
        XCTAssertEqual(EmailAddress.canonical("\"Lee\\\", Ann\" <ann@x.example>"), "ann@x.example")
    }

    /// Verify round 12: a scalar that joins a delimiter into one `Character` hides it from a scan by character.
    func testAJoiningScalarHidesNoDelimiter() {
        for joiner in ["\u{301}", "\u{200D}", "\u{FE0F}", "\u{1161}"] {
            for (raw, first) in [
                ("evil@[\(joiner)\"], \"\\\"\" <real@bank.example>", "evil@[\(joiner)\"]"),
                ("evil@x.example (\(joiner)\"), (\"\(joiner)) <real@bank.example>", "evil@x.example"),
                ("\"\(joiner)x <real@bank.example>\"\(joiner) <evil@x.example>, b@x.example", "evil@x.example"),
                ("evil@x.example,\(joiner)B <b@x.example>", "evil@x.example"),
            ] {
                XCTAssertEqual(EmailAddress.canonical(raw).map { Array($0.unicodeScalars) }, Array(first.unicodeScalars), raw)
                XCTAssertEqual(EmailAddress.entryCount(raw), 2, raw)
            }
        }
    }

    /// The strict reader of one configured address shares the check of the shape.
    func testAnUnclosedLiteralIsNoConfiguredAddress() {
        for raw in ["a@[x y", "a@[b@c", "Ann <a@[1 2>", "a@[(c)]", "a@[1.2"] {
            XCTAssertNil(EmailAddress.singleCanonical(raw), raw)
        }
        XCTAssertEqual(EmailAddress.singleCanonical("Ann <a@[10.0.0.1]>"), "a@[10.0.0.1]")
    }

    func testTheEntriesOfAHeaderAreCountedReadableOrNot() {
        for (raw, count) in [("", 0), ("Ann <a@x>", 1), ("A <a@x>, B <b@x>, broken", 3), ("A <a@x>, B <b@x", 2),
                             ("a@x, , (note)", 1), ("a@x, (B <b@x>", 2), ("\"Lee, Ann\" <a@x>", 1)] {
            XCTAssertEqual(EmailAddress.entryCount(raw), count, raw)
        }
    }
}

/// #847: what a reader changes at the edges and in the letters of an address must not make it another address.
final class EmailAddressLookAlikeTests: XCTestCase {

    private func scalars(_ text: String?) -> [Unicode.Scalar]? { text.map { Array($0.unicodeScalars) } }

    // spec-example: emlx-parser / addresses that look like a plain one
    func testAddressesThatLookLikeAPlainOne() {
        for (raw, want) in [("\u{212A}IM@x.example", "\u{212A}im@x.example"), ("<\u{A0}ann@x.example>", "\u{A0}ann@x.example"),
                            ("<ann@x.example\u{85}>", "ann@x.example\u{85}"), ("< Ann@X.example >", "ann@x.example"),
                            ("\u{C4}NN@x.example", "\u{E4}nn@x.example")] {
            XCTAssertEqual(scalars(EmailAddress.canonical(raw)), scalars(want), raw.debugDescription)
            XCTAssertEqual(scalars(EmailAddress.display(raw)), scalars(want), raw.debugDescription)
        }
    }

    /// U+212A KELVIN SIGN has the lower case form `k`, and U+0130 one that starts with an `i`.
    func testLowerCaseMakesNoASCIILetterOfAnotherOne() {
        for (raw, want) in [("\u{212A}im@x.example", "\u{212A}im@x.example"), ("Ann <ANN@BAN\u{212A}.example>", "ann@ban\u{212A}.example"),
                            ("\u{130}da@X.example", "\u{130}da@x.example")] {
            XCTAssertEqual(scalars(EmailAddress.canonical(raw)), scalars(want), raw)
            XCTAssertEqual(EmailAddress.allCanonical("a@x.example, " + raw).map { scalars($0) }, [scalars("a@x.example"), scalars(want)], raw)
            XCTAssertEqual(scalars(EmailAddress.singleCanonical(raw)), scalars(want), raw)
            XCTAssertEqual(scalars(EmailAddress.display(raw)), scalars(want), raw)
        }
        XCTAssertFalse(EmailAddress.allCanonical("\u{212A}im@x.example").contains("kim@x.example"))
    }

    /// The account list shows a mapped address only when the strict reader returns it unchanged but for case, so both
    /// sides of that comparison need the same lower case form.
    func testAnAccountWhoseAddressHoldsALookAlikeLetterKeepsIt() throws {
        let addresses = ["33333333-3333-4333-8333-333333333333": "\u{212A}IM@x.example",
                         "44444444-4444-4444-8444-444444444444": "\u{130}da@X.example",
                         "55555555-5555-4555-8555-555555555555": "Ann@x.example"]
        let storage = FileManager.default.temporaryDirectory.appendingPathComponent("accounts847-\(UUID().uuidString)")
        for id in addresses.keys {
            try FileManager.default.createDirectory(at: storage.appendingPathComponent(id), withIntermediateDirectories: true)
        }
        let previous = EnvelopeIndexReader.mailStoragePathOverride
        EnvelopeIndexReader.mailStoragePathOverride = storage.path
        defer {
            EnvelopeIndexReader.mailStoragePathOverride = previous
            try? FileManager.default.removeItem(at: storage)
        }
        let accounts = try EnvelopeIndexReader.localAccounts(mapping: addresses)
        XCTAssertEqual(accounts.map(\.id), addresses.keys.sorted())
        for account in accounts {
            XCTAssertEqual(scalars(account.address), scalars(addresses[account.id]), account.id)
        }
    }

    /// Every other letter keeps the lower case form it had, so an address in another script still compares equal.
    func testEveryOtherScalarIsLowercasedAsBefore() {
        var different: [UInt32] = [], changed = 0
        for value in (0...0x10FFFF as ClosedRange<UInt32>) {
            guard let scalar = Unicode.Scalar(value), scalar.properties.changesWhenLowercased else { continue }
            changed += 1
            let raw = "x\(scalar)x@x.example"
            if scalars(EmailAddress.canonical(raw)) != scalars(raw.lowercased()) { different.append(value) }
        }
        XCTAssertGreaterThan(changed, 1000)
        XCTAssertEqual(different, [0x130, 0x212A])
        XCTAssertEqual(EmailAddress.canonical("Ann <\u{C4}NN@B\u{DC}CHER.example>"), "\u{E4}nn@b\u{FC}cher.example")
        XCTAssertEqual(EmailAddress.canonical("\u{39F}\u{394}\u{39F}\u{3A3}@x.example"), "\u{39F}\u{394}\u{39F}\u{3A3}@x.example".lowercased())
    }

    /// Only the white space of RFC 5322 is trimmed. Anything else at the edge stays in the address, as it does in the
    /// middle: a reader that shows or compares the address sees that it is another one.
    func testOnlySpaceTabAndLineBreaksAreTrimmedFromAnAddress() {
        for edge in ["\u{A0}", "\u{2003}", "\u{3000}", "\u{85}", "\u{2028}", "\u{0B}", "\u{0C}", "\u{200B}", "\u{0}"] {
            for bare in ["\(edge)ann@x.example", "ann@x.example\(edge)", "\(edge)ann@x.example\(edge)"] {
                for raw in [bare, " \(bare)\t", "Ann <\(bare)>", "Ann < \(bare) >"] {
                    XCTAssertEqual(scalars(EmailAddress.canonical(raw)), scalars(bare), raw.debugDescription)
                    XCTAssertEqual(EmailAddress.allCanonical(raw).map { scalars($0) }, [scalars(bare)], raw.debugDescription)
                }
            }
        }
        for raw in [" ann@x.example\t", "\r\n ann@x.example \r\n", "Ann <\tann@x.example >", "Ann <\r\n ann@x.example>"] {
            XCTAssertEqual(EmailAddress.canonical(raw), "ann@x.example", raw.debugDescription)
            XCTAssertEqual(EmailAddress.allCanonical(raw), ["ann@x.example"], raw.debugDescription)
        }
    }
}
