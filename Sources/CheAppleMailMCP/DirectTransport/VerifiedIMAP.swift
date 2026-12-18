import Foundation
import MailSQLite

enum IMAPMutationFlag: String, Sendable { case seen, flagged }
enum IMAPMessageAction: Equatable, Sendable {
    case flag(IMAPMutationFlag, Bool)
    case copy(String), move(String), trash
}
enum IMAPMutationOutcome: String, Sendable { case unchanged, confirmed, unknown }

struct IMAPMutationMailboxes: Sendable {
    var selectable: [String]
    var trash: [String]
    var move: Bool
    var uidPlus: Bool
}

struct IMAPMutationMessage: Sendable {
    var uid: UInt32
    var messageID: String
    var seen: Bool
    var flagged: Bool
    var deleted: Bool
    var draft = false
}

struct IMAPTransferReceipt: Sendable {
    let sourceUID: UInt32
    let destinationUID: UInt32
    let destinationValidity: UInt32
}

protocol VerifiedIMAPSession: Sendable {
    func mutationMailboxes(needTrash: Bool) async throws -> IMAPMutationMailboxes
    func selectForMutation(_ name: String) async throws -> UInt32
    func mutationMatches(_ messageID: String) async throws -> [IMAPMutationMessage]
    func mutationContainsUID(_ uid: UInt32) async throws -> Bool
    func changeFlag(_ flag: IMAPMutationFlag, value: Bool, uid: UInt32) async throws
    func transferUID(_ uid: UInt32, destination name: String, move: Bool) async throws -> IMAPTransferReceipt?
}

/// The only errors returned by preflight contain fixed reasons. A transport
/// exception after a possible write cannot be classified as "did not happen".
struct IMAPRefusal: LocalizedError {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? { "IMAP_REFUSED: \(reason) No mutation was issued." }
}

enum VerifiedIMAP {
    private struct Transfer {
        let mailbox: String
        let generation: UInt32
        let move: Bool
    }

    static func perform(_ action: IMAPMessageAction, on target: LocalIMAPIdentity,
                        using session: any VerifiedIMAPSession,
                        requireDraft: Bool = false,
                        recheckLocal: () throws -> Void = {}) async throws -> IMAPMutationOutcome {
        if requireDraft {
            guard case .flag = action else { throw IMAPRefusal("Draft receipts cannot authorize a transfer.") }
        }
        do {
            let boxes = try await session.mutationMailboxes(needTrash: action == .trash)
            guard unique(target.mailbox, in: boxes.selectable) else {
                throw IMAPRefusal("Source mailbox is not uniquely selectable.")
            }
            // Check destination first so the final SELECT before writing is
            // always the source. Never reuse a UID across mailbox generations.
            let transfer = try await prepare(action, source: target, boxes: boxes, using: session)
            let before = try await sourceState(target, using: session)
            guard !requireDraft || before.draft else { throw IMAPRefusal("The server has not marked this message as a draft.") }
            try recheckLocal()
            try Task.checkCancellation()
            if let transfer {
                return await performTransfer(transfer, from: target, using: session)
            }
            guard case .flag(let flag, let value) = action else { throw IMAPRefusal("Unsupported action.") }
            if (flag == .seen ? before.seen : before.flagged) == value { return .unchanged }
            do {
                try await session.changeFlag(flag, value: value, uid: target.uid)
                let after = try await sourceState(target, using: session)
                guard after.draft == before.draft,
                      after.seen == (flag == .seen ? value : before.seen),
                      after.flagged == (flag == .flagged ? value : before.flagged) else { return .unknown }
                return .confirmed
            } catch { return .unknown }
        } catch let refusal as IMAPRefusal {
            throw refusal
        } catch is CapabilitiesUnreadable {
            throw IMAPRefusal("The Trash mailbox cannot be identified: the server's capabilities could not be read.")
        } catch is SpecialUseSpellingRefusal {
            // Fixed text, no server wording (#781).
            throw IMAPRefusal("The Trash mailbox cannot be identified: \(SpecialUseSpellingRefusal.reason).")
        } catch {
            throw IMAPRefusal("Unable to confirm the mailbox and message before dispatch.")
        }
    }

    private static func unique(_ name: String, in mailboxes: [String]) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 4096, name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            return false
        }
        // Reject even a canonically-equivalent spelling if it is not byte exact.
        let matches = mailboxes.filter { $0 == name }
        return matches.count == 1 && matches[0].utf8.elementsEqual(name.utf8)
    }

    private static func prepare(_ action: IMAPMessageAction, source: LocalIMAPIdentity,
                                boxes: IMAPMutationMailboxes, using session: any VerifiedIMAPSession)
        async throws -> Transfer? {
        let destination: String, move: Bool
        switch action {
        case .flag: return nil
        case .copy(let name): destination = name; move = false
        case .move(let name): destination = name; move = true
        case .trash:
            guard boxes.trash.count == 1, let name = boxes.trash.first else {
                throw IMAPRefusal("The server did not mark exactly one Trash mailbox.")
            }
            destination = name
            move = true
        }
        guard boxes.uidPlus, !move || boxes.move else {
            throw IMAPRefusal("Transfers require UIDPLUS. Moving also requires native MOVE.")
        }
        guard unique(destination, in: boxes.selectable),
              destination.caseInsensitiveCompare(source.mailbox) != .orderedSame else {
            throw IMAPRefusal("A distinct, uniquely selectable destination is required.")
        }
        let generation = try await session.selectForMutation(destination)
        guard generation > 0, try await session.mutationMatches(source.messageID).isEmpty else {
            throw IMAPRefusal("Destination is unverifiable or already contains this Message-ID.")
        }
        return Transfer(mailbox: destination, generation: generation, move: move)
    }

    private static func sourceState(_ target: LocalIMAPIdentity, using session: any VerifiedIMAPSession)
        async throws -> IMAPMutationMessage {
        guard target.uid > 0, target.uid < .max, target.uidValidity > 0,
              try await session.selectForMutation(target.mailbox) == target.uidValidity else {
            throw IMAPRefusal("The mailbox UIDVALIDITY changed or is unavailable. Sync Mail and re-read the message.")
        }
        let matches = try await session.mutationMatches(target.messageID)
        guard matches.count == 1, let state = matches.first,
              state.uid == target.uid, state.messageID.utf8.elementsEqual(target.messageID.utf8),
              !state.deleted else {
            throw IMAPRefusal("The UID and Message-ID do not identify one undeleted message.")
        }
        return state
    }

    private static func performTransfer(_ transfer: Transfer, from target: LocalIMAPIdentity,
                                        using session: any VerifiedIMAPSession) async -> IMAPMutationOutcome {
        do {
            guard let receipt = try await session.transferUID(target.uid, destination: transfer.mailbox, move: transfer.move),
                  receipt.sourceUID == target.uid, receipt.destinationUID > 0, receipt.destinationUID < .max,
                  receipt.destinationValidity == transfer.generation,
                  try await session.selectForMutation(transfer.mailbox) == transfer.generation else { return .unknown }
            let copies = try await session.mutationMatches(target.messageID)
            guard copies.count == 1, let copy = copies.first, copy.uid == receipt.destinationUID,
                  !copy.deleted, copy.messageID.utf8.elementsEqual(target.messageID.utf8) else { return .unknown }
            if transfer.move {
                guard try await session.selectForMutation(target.mailbox) == target.uidValidity,
                      try await !session.mutationContainsUID(target.uid),
                      try await session.mutationMatches(target.messageID).isEmpty else { return .unknown }
            } else {
                _ = try await sourceState(target, using: session)
            }
            return .confirmed
        } catch { return .unknown }
    }
}
