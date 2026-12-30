import Foundation

/// `--draft-review prepare …` and `--draft-review compare …`. Offline: no network, no rendering, no sending.
public enum DraftReviewCommand {
    public static let flag = "--draft-review"
    /// Compiled into every binary that knows the flag. The plugin looks for it first, because an older binary would
    /// start the server.
    public static let marker = "che-apple-mail-mcp/draft-review/1"
    static let usage = """
        \(marker)
        usage: --draft-review prepare --source FILE --output NEW_DIRECTORY
               --draft-review compare --review DIRECTORY --current-source FILE --received FILE
        """

    /// 0: done. 1: a file could not be read or reviewed. 2: the comparison found a difference. 64: wrong arguments.
    public static func run(_ arguments: [String]) -> (status: Int32, output: String, error: String) {
        do {
            if let paths = options(arguments, "prepare", ["--source", "--output"]) {
                return (0, try line(Review.prepare(source: paths[0], output: paths[1])), "")
            }
            if let paths = options(arguments, "compare", ["--review", "--current-source", "--received"]) {
                let result = try Review.compare(bundle: paths[0], current: paths[1], received: paths[2])
                return (result.status == .ready ? 0 : 2, try line(result), "")
            }
            return (64, "", usage + "\n")
        } catch {
            return (1, "", "RENDER_REVIEW_UNAVAILABLE: \(error)\n")
        }
    }

    private static func line(_ value: some Encodable) throws -> String {
        String(decoding: try JSONEncoder.canonical.encode(value), as: UTF8.self) + "\n"
    }

    /// The values of `names` in their order, when the arguments are exactly `action` and each name once with its value.
    private static func options(_ arguments: [String], _ action: String, _ names: [String]) -> [String]? {
        guard arguments.first == action, arguments.count == 1 + 2 * names.count else { return nil }
        var values: [String: String] = [:]
        for index in stride(from: 1, to: arguments.count, by: 2) { values[arguments[index]] = arguments[index + 1] }
        let found = names.compactMap { values[$0] }
        return found.count == names.count && !found.contains("") ? found : nil
    }
}
