import Foundation

/// The part ids that the Envelope Index records for the attachments of one message
/// (#183, #773). A part id is the name of the attachment's directory in Mail's cache.
///
/// Every entry point that looks into the cache takes this value and it has no default,
/// because leaving it out used to mean "the index has nothing to say", so a list and a
/// save could answer differently. Outside this module it is only made from what the
/// index said. A read that failed is a state of its own: it gives no part id, and it
/// does not count as "no row disagrees".
public struct AttachmentPartIds: Sendable {

    private enum State {
        case rows([String: [String]])
        case unreadable
    }

    private let state: State

    /// From the rows of `EnvelopeIndexReader.listAttachments(messageId:)`.
    public init(rows: [[String: Any]]) {
        var ids = [String: [String]]()
        for row in rows {
            // A row without a part id keeps its place, as an empty id: the first row with a
            // name decides, and a later one may belong to another part.
            if let name = row["name"] as? String {
                ids[name, default: []].append(row["attachment_id"] as? String ?? "")
            }
        }
        state = .rows(ids)
    }

    private init(state: State) { self.state = state }

    static let unreadable = AttachmentPartIds(state: .unreadable)

    /// Reads the rows of a message. A failure goes to `onFailure` and is kept as such in
    /// the result, so the caller can go on with the lookups that need no index.
    public static func read(
        from reader: EnvelopeIndexReader, messageId: Int, onFailure: (Error) -> Void
    ) -> AttachmentPartIds {
        do {
            return AttachmentPartIds(rows: try reader.listAttachments(messageId: messageId))
        } catch {
            onFailure(error)
            return .unreadable
        }
    }

    /// The directory to look into for this name (#183): the one of the first row, as
    /// the first part with a name is the one that is saved. Nil when that row has no part id.
    func directory(for name: String) -> String? {
        guard case .rows(let ids) = state else { return nil }
        guard let first = ids[name]?.first, !first.isEmpty else { return nil }
        return first
    }

    /// Whether nothing in the index speaks against this MIME part number for this name
    /// (#773). An index that could not be read has not agreed.
    func allows(number: String, for name: String) -> Bool {
        guard case .rows(let ids) = state else { return false }
        return ids[name]?.allSatisfy { $0.isEmpty || $0 == number } ?? true
    }
}
