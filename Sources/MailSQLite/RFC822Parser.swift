import Foundation

/// Parser for RFC 822 email headers.
/// Handles header folding (continuation lines) and RFC 2047 encoded-word decoding.
public enum RFC822Parser {

    /// Parse raw message data and extract headers as a dictionary.
    /// Header names are lowercased. Values are decoded (folding removed, RFC 2047 decoded).
    ///
    /// The header block ends at the first blank line, `\r\n\r\n` or `\n\n`,
    /// whichever starts first (#715).
    ///
    /// - Parameter data: Raw RFC 822 message data.
    /// - Returns: Dictionary mapping lowercase header names to decoded values.
    public static func parseHeaders(from data: Data) -> [String: String] {
        parseHeaders(from: data, decodingWords: true)
    }

    /// `decodingWords` false leaves RFC 2047 encoded words as they stand (#478).
    static func parseHeaders(from data: Data, decodingWords: Bool) -> [String: String] {
        // headerBlockEnd returns absolute Data indexes (slice-safe per #72).
        if let end = headerBlockEnd(in: data) {
            return parseHeaderBlock(data[data.startIndex..<end.headerEnd], decodingWords: decodingWords)
        }
        // No body separator found — treat entire data as headers.
        return parseHeaderBlock(data, decodingWords: decodingWords)
    }

    /// The Message-ID value for a parsed header dictionary: `""` when the message has no such
    /// header. The one place `readEmail` (so `get_email`, `get_emails_batch` and the batch
    /// export) and the header-only reader (#682) take the value from, so they cannot drift.
    static func messageID(in headers: [String: String]) -> String {
        headers["message-id"] ?? ""
    }

    /// Find the absolute Data index where the body begins (after the first
    /// blank line, `\r\n\r\n` or `\n\n`, whichever starts first, #715).
    /// Returns an index suitable for `data[returnedIndex...]`, or nil if no
    /// separator is found.
    ///
    /// **Slice safety (#72)**: `data` may be a slice with non-zero
    /// `startIndex`. The returned value is an absolute Data index relative
    /// to the original buffer — callers can write `data[offset...]` and
    /// `data.endIndex` directly without manual `data.startIndex` arithmetic.
    public static func headerBodySplitOffset(in data: Data) -> Int? {
        headerBlockEnd(in: data)?.bodyStart
    }

    // MARK: - Private

    /// The one scan both public functions share (#715): the first blank line of
    /// either kind. `headerEnd` is the absolute index of the first byte of the
    /// separator (the header slice is `data[..<headerEnd]`), `bodyStart` the
    /// index just after it.
    ///
    /// The scan is a single pass, so the earliest start wins. The two patterns
    /// cannot start on the same byte (CR versus LF) and `\r\n\r\n` holds no
    /// `\n\n`, so the order of the two checks does not matter. A blank line
    /// whose ends differ matches only when it contains `\n\n`: `\r\n\n` ends
    /// at its second byte (the header slice then ends in a lone CR), `\n\r\n`
    /// is not a blank line, as before.
    ///
    /// Honors `data.startIndex` (slice safety, #72).
    private static func headerBlockEnd(in data: Data) -> (headerEnd: Int, bodyStart: Int)? {
        guard data.count >= 2 else { return nil }
        let last = data.endIndex - 1   // last valid byte index; a pattern start is always before it
        for i in data.startIndex..<last {
            let b = data[i]
            if b == 0x0A {
                if data[i + 1] == 0x0A { return (i, i + 2) }
            } else if b == 0x0D, i + 3 <= last,
                      data[i + 1] == 0x0A, data[i + 2] == 0x0D, data[i + 3] == 0x0A {
                return (i, i + 4)
            }
        }
        return nil
    }

    /// The characters that end a header line: CR and LF only (#555).
    private static let lineBreaks = CharacterSet(charactersIn: "\r\n")

    private static func parseHeaderBlock(_ data: Data, decodingWords: Bool) -> [String: String] {
        let text = ByteDecoding.utf8OrLatin1(data)

        // Unfold continuation lines: replace \r\n + whitespace with single space. `.literal`, because the default
        // compares by character: white space before a combining scalar did not match, and the line was lost (#478).
        let unfolded = ["\r\n ", "\r\n\t", "\n ", "\n\t"].reduce(text) {
            $0.replacingOccurrences(of: $1, with: " ", options: .literal)
        }

        var headers: [String: String] = [:]
        // Only CR and LF end a header line (RFC 5322 §2.2; a bare CR is kept
        // as a line end, as before). `CharacterSet.newlines` also holds U+000B,
        // U+000C, U+0085, U+2028 and U+2029: splitting on it cut a value at any
        // of those and turned a `Name: value` tail into a forged header (#555).
        // The split is scalar based on purpose — `"\r\n"` is one Swift
        // `Character`, so a Character-based split would stop splitting CRLF.
        let lines = unfolded
            .replacingOccurrences(of: "\r\n", with: "\n", options: .literal)
            .components(separatedBy: RFC822Parser.lineBreaks)
        for line in lines {
            guard let colonIdx = line.unicodeScalars.firstIndex(of: ":") else { continue }
            let name = String(line.unicodeScalars[..<colonIdx]).lowercased().trimmingCharacters(in: .whitespaces)
            let value = String(line.unicodeScalars[line.unicodeScalars.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
            // Structured MIME headers (Content-Type, Content-Disposition, …)
            // are NOT RFC 2047-decoded at the raw-header level. Per RFC 2047
            // §5 an encoded-word may not appear in a structured field body;
            // the only place a filename encoded-word legitimately surfaces is
            // inside a `filename`/`name` parameter, which MIMEParser decodes
            // per-parameter (`resolveFilename` → `decodeRFC2047IfApplicable`).
            // A header-level scan decodes encoded-words fully contained in one
            // RFC 2231 continuation segment but mangles ones whose `=?` opener
            // straddles the `"; filename*N="` boundary — leaving a
            // half-decoded value the per-parameter decoder can no longer
            // recognise, so the attachment is silently dropped (#115).
            headers[name] = name.hasPrefix("content-") || !decodingWords ? value : decodeRFC2047(value)
        }
        return headers
    }

    // MARK: - RFC 2047 Encoded-Word Decoding

    /// Decode RFC 2047 encoded-words in a header value.
    /// Format: =?charset?encoding?encoded_text?=
    /// encoding: B = base64, Q = quoted-printable
    static func decodeRFC2047(_ value: String) -> String {
        var search = TerminatorSearch(measure: terminatorSearchWorkProbe != nil)
        var result = ""
        var remaining = value[value.startIndex...]
        var lastWasEncodedWord = false

        // A run of adjacent encoded-words sharing one charset (#352).
        //
        // Decoding each word to a String on its own is wrong whenever a
        // multi-byte character straddles the word boundary: RFC 2047 §5 says an
        // encoded-word must hold an integral number of characters, and real
        // encoders break that by chunking the transport stream at a fixed
        // width. Measured on the reported subject: all three words had
        // well-formed base64 and none of their byte runs was valid UTF-8 alone.
        //
        // So the transport decode (base64 / QP) stays per word, and the CHARSET
        // conversion is applied once to the run's concatenated bytes.
        //
        // Three things the first version of this fix got wrong (#352 verify,
        // cross-model — all three reproduced before changing anything):
        //
        //  1. Runs were broken on the charset LABEL, so `utf-8` followed by
        //     `utf8` — aliases `stringEncoding(for:)` already maps to the same
        //     encoding — never joined. Runs now break on the RESOLVED encoding.
        //  2. One undecodable word poisoned the whole run: `A` + an invalid
        //     byte emitted BOTH words raw, losing an `A` the old code decoded.
        //     A run that fails as a whole now replays the old per-word
        //     algorithm, so the fallback really is what it claims to be.
        //  3. The whitespace between two words was dropped before knowing
        //     whether the second would join the run, so a transport failure
        //     silently deleted it. It is now held and committed only once the
        //     outcome is known.
        struct RunWord { let bytes: Data; let range: Range<String.Index> }
        var runEncoding: String.Encoding?
        var runWords: [RunWord] = []
        /// LWS after the last run word, not yet committed either way.
        var heldSeparator: Substring?

        /// Emit the open run. Returns whether the last thing emitted counts as
        /// a decoded encoded-word — which is what decides, per RFC 2047 §6.2,
        /// whether a following separator is dropped or kept.
        func flushRun() -> Bool {
            guard let encoding = runEncoding, !runWords.isEmpty else { return lastWasEncodedWord }
            defer { runEncoding = nil; runWords = [] }

            let joined = runWords.reduce(into: Data()) { $0.append($1.bytes) }
            if let decoded = ByteDecoding.string(from: joined, encoding: encoding) {
                result += decoded
                return true
            }

            // The run does not decode as a unit. Replay the pre-#352 per-word
            // behaviour so this path is byte-identical to what it replaced:
            // each word that decodes alone still decodes, each that does not is
            // emitted verbatim, and a separator survives exactly when the word
            // before it failed.
            var lastOK = false
            for (i, word) in runWords.enumerated() {
                if i > 0, !lastOK {
                    result += value[runWords[i - 1].range.upperBound..<word.range.lowerBound]
                }
                if let decoded = ByteDecoding.string(from: word.bytes, encoding: encoding) {
                    result += decoded
                    lastOK = true
                } else {
                    result += value[word.range]
                    lastOK = false
                }
            }
            return lastOK
        }

        /// Close the run and settle the held separator with it.
        func closeRun() {
            let decodedLast = flushRun()
            if let separator = heldSeparator {
                if !decodedLast { result += separator }
                heldSeparator = nil
            }
            lastWasEncodedWord = decodedLast
        }

        while !remaining.isEmpty {
            guard let startRange = remaining.range(of: "=?", options: .literal) else {
                closeRun()
                result += remaining
                break
            }

            let prefix = remaining[remaining.startIndex..<startRange.lowerBound]
            let prefixIsLWS = !prefix.isEmpty && prefix.unicodeScalars.allSatisfy {
                $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r"
            }
            if prefix.isEmpty {
                // nothing between the words
            } else if lastWasEncodedWord && prefixIsLWS {
                // RFC 2047 §6.2: LWS between two encoded-words is dropped — but
                // only if what follows really is one. Hold it until we know.
                // (Iterates unicodeScalars because Swift treats "\r\n" as a
                // single grapheme cluster that equals no individual literal.)
                heldSeparator = prefix
            } else {
                closeRun()
                result += prefix
            }

            let afterEq = remaining[startRange.upperBound...]
            guard let parsed = parseEncodedWord(afterEq, search: &search) else {
                closeRun()
                result += "=?"
                remaining = remaining[startRange.upperBound...]
                lastWasEncodedWord = false
                continue
            }

            // Transport decode only — the charset conversion belongs to the run.
            var bytes: Data?
            if parsed.encoding == "B" {
                bytes = Data(base64Encoded: parsed.text)
            } else if parsed.encoding == "Q" {
                // In encoded-words, `_` stands for space (not literal underscore).
                bytes = decodeQuotedPrintableBytes(
                    parsed.text.replacingOccurrences(of: "_", with: " "))
            }

            if let bytes = bytes {
                let encoding = stringEncoding(for: parsed.charset)
                // Compare the RESOLVED encoding, not the label: `utf-8` and
                // `utf8` are the same encoding and must share a run.
                if let open = runEncoding, open != encoding {
                    closeRun()
                }
                if runEncoding == nil { runEncoding = encoding }
                runWords.append(RunWord(
                    bytes: bytes,
                    range: startRange.lowerBound..<parsed.endIndex))
                // The separator now sits INSIDE the run's source span.
                heldSeparator = nil
                lastWasEncodedWord = true
            } else {
                // Cannot even transport-decode: this word joins no run.
                let decodedLast = flushRun()
                if let separator = heldSeparator {
                    if !decodedLast { result += separator }
                    heldSeparator = nil
                }
                result += String(remaining[startRange.lowerBound..<parsed.endIndex])
                lastWasEncodedWord = false
            }

            remaining = remaining[parsed.endIndex...]
        }

        closeRun()
        if let separator = heldSeparator { result += separator }
        terminatorSearchWorkProbe?(search.work)
        return result
    }

    /// #720 test seam: when set, `decodeRFC2047` reports once per call how many
    /// characters its searches examined: the search for the `?` that ends a
    /// charset and the search for the end of an encoded-word (`?=`). The
    /// work-count tests read it instead of a clock. Nothing is measured while it
    /// is nil, so production pays one nil check per call. It is not
    /// synchronized: tests set and clear it around one call, and it must not be
    /// set while other code decodes concurrently.
    nonisolated(unsafe) static var terminatorSearchWorkProbe: ((Int) -> Void)?

    /// State of the searches for `?=` within one `decodeRFC2047` call.
    private struct TerminatorSearch {
        /// Whether to count (only when the probe is set).
        let measure: Bool
        /// Characters examined by the searches so far; only filled when `measure`.
        var work = 0
        /// A search that started here found no `?=`, so none can be found from
        /// here on either: `decodeRFC2047` only moves forward. Remembering it is
        /// what keeps a value with many openers and no terminator linear.
        var absentFrom: Substring.Index?
        /// The last search for the `?` that ends a charset: where it started, and the `?` it found
        /// (nil: none from there on). Every search runs over a suffix of the same value to its end,
        /// so a search that starts later but not after that `?` finds the same one, and after a
        /// nil none. The search compares Characters: a `?` joined with a following mark is not a
        /// `?`, while the opener search (literal) still finds the `=?` in front of it, so without
        /// this every such opener scanned to the end of the value.
        var question: (from: Substring.Index, at: Substring.Index?)?
        /// The last check of what follows a charset's `?` (the encoding letter and the second `?`),
        /// keyed by that `?`. The `?` is a whole Character found from a start at or before it, and
        /// the Characters after it do not depend on where the search started, so the answer is the
        /// same for every opener that reaches that `?`.
        var afterCharset: (q1: Substring.Index, result: (encoding: String, textStart: Substring.Index)?)?
    }

    /// #352 verify: lets the differential test drive the pre-fix reference
    /// algorithm through the same tokenizer, so any divergence it reports is a
    /// real behavioural difference and not a second parser disagreeing.
    static func parseEncodedWordForTesting(_ input: Substring) -> (charset: String, encoding: String, text: String, endIndex: Substring.Index)? {
        var search = TerminatorSearch(measure: false)
        guard let w = parseEncodedWord(input, search: &search) else { return nil }
        return (w.charset, w.encoding, w.text, w.endIndex)
    }

    private struct EncodedWord {
        let charset: String
        let encoding: String
        let text: String
        let endIndex: Substring.Index
    }

    /// The encoding letter after the charset's `?` at `q1`, and where the text starts (after the
    /// second `?`); nil when they are not there. Looking at a Character is not constant work (it
    /// can carry any number of combining marks), so the caller remembers the answer per `q1`.
    private static func encodingAndTextStart(
        _ input: Substring, q1: Substring.Index, search: inout TerminatorSearch
    ) -> (encoding: String, textStart: Substring.Index)? {
        // Find encoding: single char after charset's ?
        let afterQ1 = input.index(after: q1)
        guard afterQ1 < input.endIndex else { return nil }
        if search.measure { search.work += input[afterQ1].unicodeScalars.count }
        let encoding = String(input[afterQ1]).uppercased()
        guard encoding == "B" || encoding == "Q" else { return nil }

        // After encoding there must be another ?
        let q2 = input.index(after: afterQ1)
        if search.measure, q2 < input.endIndex { search.work += input[q2].unicodeScalars.count }
        guard q2 < input.endIndex, input[q2] == "?" else { return nil }

        return (encoding, input.index(after: q2))
    }

    /// Parse an encoded word after the initial "=?" has been consumed.
    /// Input starts right after "=?" — e.g., "utf-8?Q?=E9=84=AD?= rest"
    private static func parseEncodedWord(_ input: Substring, search: inout TerminatorSearch) -> EncodedWord? {
        // Find charset: everything up to first ?
        // The search for that `?` is remembered for the call (#720): a later opener that starts at or
        // after where the last search started, and not after the `?` it found, gets the same answer.
        let q1: Substring.Index
        if let last = search.question, input.startIndex >= last.from,
           last.at.map({ input.startIndex <= $0 }) ?? true {
            guard let at = last.at else { return nil }
            q1 = at
        } else {
            let questionMark = input.firstIndex(of: "?")
            if search.measure {
                search.work += input.distance(from: input.startIndex, to: questionMark ?? input.endIndex)
            }
            search.question = (input.startIndex, questionMark)
            guard let at = questionMark else { return nil }
            q1 = at
        }

        // Everything from here to the start of the text depends only on q1, so it is worked out
        // once per q1 for the call (#720): openers that reach the same `?` get the same answer.
        let encoding: String
        let textStart: Substring.Index
        if let last = search.afterCharset, last.q1 == q1 {
            guard let known = last.result else { return nil }
            (encoding, textStart) = known
        } else {
            let result = encodingAndTextStart(input, q1: q1, search: &search)
            search.afterCharset = (q1, result)
            guard let known = result else { return nil }
            (encoding, textStart) = known
        }

        // Find the closing ?= — search from after the text-start ?
        let textRegion = input[textStart...]
        if let absent = search.absentFrom, textStart >= absent { return nil }
        let found = textRegion.range(of: "?=", options: .literal)
        if search.measure {
            search.work += textRegion.distance(from: textStart, to: found?.upperBound ?? textRegion.endIndex)
        }
        guard let endRange = found else {
            search.absentFrom = textStart
            return nil
        }

        let text = String(textRegion[textRegion.startIndex..<endRange.lowerBound])
        // Copied only now that the word is complete: the word is consumed, so these copies never
        // overlap (copying before the checks made every rejected opener copy to the same `?`).
        let charset = String(input[input.startIndex..<q1])

        return EncodedWord(
            charset: charset,
            encoding: encoding,
            text: text,
            endIndex: endRange.upperBound
        )
    }

    // `decodeBase64` / `decodeQuotedPrintableWord` (per-word transport + charset
    // in one step) were removed by #352: converting each word to a String is
    // precisely the bug. The transport decode is now inline in `decodeRFC2047`
    // and the charset conversion happens once per run.

    static func decodeQuotedPrintableBytes(_ text: String) -> Data? {
        decodeQuotedPrintable(text) { out, literal in out.append(contentsOf: literal.utf8) }
    }

    /// Quoted-printable over raw bytes, as in a `quoted-printable` body part.
    /// A byte that is not part of an escape is kept as that byte: raw 8-bit
    /// bytes do occur inside quoted-printable parts, and going through the
    /// `String` overload would re-encode each of them as UTF-8 (#561).
    static func decodeQuotedPrintableBytes(_ raw: Data) -> Data? {
        decodeQuotedPrintable(ByteDecoding.latin1String(raw)) { out, literal in
            for scalar in literal.unicodeScalars { out.append(UInt8(truncatingIfNeeded: scalar.value)) }
        }
    }

    private static func decodeQuotedPrintable(
        _ text: String,
        appendLiteral: (inout Data, String) -> Void
    ) -> Data? {
        var data = Data()
        var i = text.startIndex
        while i < text.endIndex {
            let ch = text[i]
            if ch == "=" {
                let next1 = text.index(after: i)
                guard next1 < text.endIndex else {
                    data.append(contentsOf: "=".utf8)
                    break
                }
                let next2 = text.index(after: next1)
                guard next2 < text.endIndex else {
                    // #626: a soft break can be the last thing in the input;
                    // only a character that is not a line break is a
                    // truncated escape.
                    if !isLineBreak(text[next1]) {
                        appendLiteral(&data, String(text[i...next1]))
                    }
                    break
                }
                if let byte = HexEscape.byte(text[next1], text[next2]) {
                    data.append(byte)
                    i = text.index(after: next2)
                    continue
                }
                // Soft line break (RFC 2045 §6.7): `=` at end of line, the
                // line break itself removed.
                //
                // #339: this compared a Character against "\r" and "\n" — and
                // Swift folds "\r\n" into ONE extended grapheme cluster that
                // equals NEITHER. So a CRLF soft break (the majority of real
                // wire traffic) fell through to the "not a valid escape" path
                // and was emitted verbatim, splitting words across lines. Bare
                // LF happened to work, which is why the defect survived. Same
                // trap `decodeRFC2047` documents for its LWS scan (#125);
                // decompose to scalars rather than compare whole clusters.
                if isLineBreak(text[next1]) {
                    i = text.index(after: next1)
                    continue
                }
                data.append(contentsOf: "=".utf8)
                i = next1
                continue
            }
            appendLiteral(&data, String(ch))
            i = text.index(after: i)
        }
        return data
    }

    /// Whether a character is a line break. Works on scalars because `\r\n`
    /// is one grapheme that equals neither `\r` nor `\n` (#339).
    private static func isLineBreak(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { $0 == "\r" || $0 == "\n" }
    }

    /// Map charset name to Swift String.Encoding.
    static func stringEncoding(for charset: String) -> String.Encoding {
        switch charset.lowercased() {
        case "utf-8", "utf8":
            return .utf8
        case "iso-8859-1", "latin1":
            return .isoLatin1
        case "iso-8859-2":
            return .isoLatin2
        case "iso-2022-jp":
            return .iso2022JP
        case "euc-jp":
            return .japaneseEUC
        case "shift_jis", "shift-jis":
            return .shiftJIS
        case "big5":
            let cfEnc = CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.big5.rawValue)
            )
            return String.Encoding(rawValue: cfEnc)
        case "gb2312", "gbk", "gb18030":
            let cfEnc = CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
            return String.Encoding(rawValue: cfEnc)
        case "windows-1252", "cp1252":
            return .windowsCP1252
        case "us-ascii", "ascii":
            return .ascii
        default:
            return .utf8
        }
    }
}
