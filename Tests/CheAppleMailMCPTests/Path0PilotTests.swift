import Foundation
import CheMCPKit
import SQLite3
import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

/// Opt-in, single-account check. No SMTP, no Mail automation, no local writes
/// to the mail store. Never enable as part of an unattended or full test run.
final class Path0PilotTests: XCTestCase {
    private enum Stop: Error {
        case account, credential, session, mailbox, existing, append, receipt, ownership
        case localIdentity, status, verify, cleanup
    }

    func testSelfDraftOnly() async throws {
        let mode = ProcessInfo.processInfo.environment["CHE_MAIL_PATH0_PILOT"]
        try XCTSkipUnless(mode == "preflight" || mode == "self-draft",
                          "Requires explicit authorization for the single configured pilot")
        let directory = ClassificationPolicyStore.defaultDirectory
        guard let config = try? DirectTransportConfig.load(from: directory.appendingPathComponent(DirectTransportConfig.fileName)),
              config.accounts.count == 1, let account = config.accounts.first,
              account.imap.host == "imap.mail.me.com", account.imap.port == 993,
              account.draftsMailbox != nil, AppendDraftTool.isBareAddress(account.address) else { throw Stop.account }
        guard let password = try? DirectTransportCredential.read(address: account.address),
              !password.isEmpty else { throw Stop.credential }
        let connection: SwiftMailSession
        do { connection = try await SwiftMailSession.open(account: account, password: password) }
        catch { throw Stop.session }
        do {
            let drafts = try await connection.draftsMailbox()
            let boxes = try await connection.mutationMailboxes(needTrash: false)
            let generation = try await connection.selectForMutation(drafts)
            let storage = URL(fileURLWithPath: EnvelopeIndexReader.mailStoragePath, isDirectory: true)
            let localGeneration = try LocalIMAPIdentity.generation(
                at: storage, account: account.accountID, components: drafts.components(separatedBy: "/"))
            guard drafts == account.draftsMailbox, boxes.selectable.filter({ $0 == drafts }).count == 1,
                  boxes.uidPlus, generation == localGeneration, generation != 0 else { throw Stop.mailbox }
            let reader = try EnvelopeIndexReader(databasePath: EnvelopeIndexReader.defaultDatabasePath,
                                                 accountMapping: [account.accountID: account.address])
            print("PILOT preflight passed: UIDPLUS, selectable Drafts and matching local generation")
            if mode == "self-draft" {
                try await probe(account, connection, drafts, generation, reader, password)
            }
        } catch {
            await connection.close()
            // No server text, message content or account details on stderr.
            throw error as? Stop ?? Stop.mailbox
        }
        await connection.close()
    }

    private func probe(_ account: DirectTransportConfig.Account, _ connection: SwiftMailSession,
                       _ drafts: String, _ generation: UInt32, _ reader: EnvelopeIndexReader,
                       _ password: String) async throws {
        let token = UUID()
        let subject = "測試 Path0 " + token.uuidString
        let built = DraftMessage.build(fromName: nil, fromAddress: account.address, to: [account.address],
                                       cc: [], bcc: [], subject: subject, body: token.uuidString,
                                       date: Date(), messageIDLocalPart: token)
        let lock = SendRecordStore(directory: ClassificationPolicyStore.defaultDirectory)
        let messageID = built.messageID
        func findOwned() async throws -> FetchedDraft {
            let hits = try await connection.drafts(withMessageID: messageID, in: drafts)
            guard hits.count == 1, let hit = hits.first, hit.messageID == messageID,
                  hit.uidValidity == generation, hit.uid > 0, hit.uid != UInt32.max else { throw Stop.receipt }
            let draft = try await connection.fetchDraft(hit, in: drafts)
            let fields = try BccRemoval.fields(in: draft.message)
            let to = fields.filter { $0.name == "to" }.map { $0.value.trimmingCharacters(in: .whitespaces) }
            guard draft.uid == hit.uid, draft.messageID == messageID, draft.uidValidity == generation,
                  !draft.hasInvalidRecipient, !draft.hasInvalidSender,
                  draft.from == [account.address], draft.recipients == [account.address],
                  to == [account.address], !fields.contains(where: { ["cc", "bcc"].contains($0.name) }),
                  draft.message.range(of: Data(("\r\n\r\n" + token.uuidString + "\r\n").utf8)) != nil
            else { throw Stop.ownership }
            return draft
        }

        let receipt = try await lock.withSubmissionLock {
            guard try await connection.drafts(withMessageID: messageID, in: drafts).isEmpty else { throw Stop.existing }
            print("PILOT new self-only fixture \(token.uuidString)")
            return await AppendDraftFlow(session: connection).run(built)
        }
        guard receipt.outcome != .notAppended else { throw Stop.append }
        var failure: Stop?
        var createdUID: UInt32?
        do {
            let owned = try await findOwned()
            guard receipt.uid == nil || receipt.uid == owned.uid,
                  receipt.uidValidity == nil || receipt.uidValidity == owned.uidValidity else { throw Stop.receipt }
            createdUID = owned.uid
            print("PILOT verified To=self, From=self, Cc/Bcc absent, ID, UID, generation and body token")
            try await exercise(owned, account, connection, drafts, reader, password, receipt)
        } catch {
            if let error = error as? IMAPRefusal { print("PILOT verification refused: \(error.reason)") }
            failure = error as? Stop ?? Stop.verify
        }

        // Re-prove ownership immediately before the one-UID removal, even if
        // the flag test failed. Never remove a pre-existing or different row.
        do {
            try await lock.withSubmissionLock {
                let draft = try await findOwned()
                guard createdUID == nil || draft.uid == createdUID,
                      receipt.uid == nil || draft.uid == receipt.uid,
                      receipt.uidValidity == nil || receipt.uidValidity == draft.uidValidity,
                      await connection.canExpungeOneMessage() else { throw Stop.ownership }
                try await connection.removeDraft(draft, in: drafts)
                guard try await connection.selectForMutation(drafts) == generation,
                      try await !connection.mutationContainsUID(draft.uid),
                      try await connection.drafts(withMessageID: messageID, in: drafts).isEmpty
                else { throw Stop.cleanup }
            }
        } catch { throw Stop.cleanup }
        print("PILOT cleanup verified: test UID absent, zero matching Message-IDs")
        if let failure { throw failure }
    }

    private func exercise(_ draft: FetchedDraft, _ account: DirectTransportConfig.Account,
                          _ connection: SwiftMailSession, _ drafts: String, _ reader: EnvelopeIndexReader,
                          _ password: String, _ receipt: AppendDraftResult) async throws {
        guard let id = draft.messageID else { throw Stop.receipt }
        let target = LocalIMAPIdentity(accountID: account.accountID, mailbox: drafts, uid: draft.uid,
                                       uidValidity: draft.uidValidity, messageID: id)
        let services = DirectTransportServices(
            stateDirectory: ClassificationPolicyStore.defaultDirectory,
            password: { name in name == account.address ? password : nil },
            openSession: DirectTransportServices.live.openSession)
        let server = try await CheAppleMailMCPServer(appAccess: .never, directTransport: services)
        guard receipt.outcome == .appended, receipt.uid == draft.uid, receipt.uidValidity == draft.uidValidity,
              receipt.messageID == id, receipt.mailbox == drafts else { throw Stop.receipt }
        let receiptSelector: [String: Value] = ["draft_receipt": try JSONDecoder().decode(Value.self,
            from: Data(AppendDraftTool.render(receipt).utf8))]
        // Exercise both receipt flags immediately. If Mail catches up, exercise
        // the local proof for the two reverse transitions on the same draft.
        var localSelector: [String: Value]?
        for (tool, key, value) in [("mark_read", "read", false), ("flag_email", "flagged", true),
                                   ("mark_read", "read", true), ("flag_email", "flagged", false)] {
            let restoring = (key == "read") == value
            let selector: [String: Value]
            if restoring {
                guard let localSelector else { throw Stop.localIdentity }
                selector = localSelector
            } else {
                selector = receiptSelector
            }
            let args: [String: Value] = [
                "transport": .string("imap"), "mailbox": .string(drafts),
                "account_id": .string(account.accountID), "account_name": .string(account.address),
                key: .bool(value)
            ]
            let response = try await server.executeToolCall(name: tool, arguments: args.merging(selector) { a, _ in a })
            guard let result = try JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any],
                  let outcome = result["outcome"] as? String,
                  outcome == "confirmed" else { throw Stop.status }
            guard try await connection.selectForMutation(drafts) == draft.uidValidity else { throw Stop.receipt }
            let copies = try await connection.mutationMatches(id)
            guard copies.count == 1, let copy = copies.first, copy.uid == draft.uid, copy.draft, !copy.deleted,
                  (key == "read" ? copy.seen : copy.flagged) == value else { throw Stop.verify }
            var synced = false
            for _ in 0..<15 {
                if let local = try localRow(reader, id: id),
                   let evidence = try? reader.localIMAPIdentity(rowID: local,
                       storage: URL(fileURLWithPath: EnvelopeIndexReader.mailStoragePath)), evidence == target,
                   let state = try? reader.getEmailMetadata(messageId: local), state[key] as? Bool == value {
                    synced = true
                    localSelector = ["id": .string(String(local)), "expected_message_id": .string(id)]
                    break
                }
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }
            let proof = selector["id"] == nil ? "receipt" : "local"
            print("PILOT \(proof) \(key)=\(value) \(outcome), independent server read verified, local_sync=\(synced)")
            // A successful IMAP read alone is insufficient for this experiment.
            // Propagate the failure via probe(), which still cleans up the draft.
            guard synced else { throw Stop.localIdentity }
        }
    }

    private func localRow(_ reader: EnvelopeIndexReader, id: String) throws -> Int? {
        let sql = """
            SELECT m.ROWID FROM messages m JOIN message_global_data g ON g.ROWID=m.global_message_id
            WHERE g.message_id_header=? AND m.deleted=0 LIMIT 2
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(reader.db, sql, -1, &stmt, nil) == SQLITE_OK else { throw Stop.localIdentity }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_bind_text(stmt, 1, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
        else { throw Stop.localIdentity }
        var rows: [Int] = []
        try reader.forEachRow(stmt, "fixture") { rows.append(Int(sqlite3_column_int64(stmt, 0))) }
        return rows.count == 1 ? rows.first : nil
    }
}
