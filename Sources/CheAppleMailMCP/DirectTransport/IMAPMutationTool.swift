import Foundation
import MailSQLite
import CheMCPKit

/// An explicit, account-scoped request. Never try a second route after
/// entering this tool, including when a connection or read-back fails.
enum IMAPMutationTool {
    struct Input {
        enum Selector {
            case local(Int)
            case draft(LocalIMAPIdentity)
        }
        let selector: Selector
        let mailbox: String
        let accountName: String
        let accountID: String?
        let expectedMessageID: String?
        let action: IMAPMessageAction

        init(tool: String, arguments: [String: Value]) throws {
            func text(_ name: String) throws -> String {
                guard case .string(let value)? = arguments[name], !value.isEmpty, value.utf8.count <= 4096,
                      value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else {
                    throw MailError.invalidParameter("\(name) must be a nonempty single-line string")
                }
                return value
            }
            func boolean(_ name: String) throws -> Bool {
                guard case .bool(let flag)? = arguments[name] else {
                    throw MailError.invalidParameter("\(name) must be a boolean")
                }
                return flag
            }
            guard arguments["transport"] == .string("imap") else {
                throw MailError.invalidParameter("Direct mutation requires transport=imap")
            }
            accountName = try text("account_name")
            accountID = arguments["account_id"] == nil ? nil : try text("account_id")
            if let accountID, UUID(uuidString: accountID) == nil {
                throw MailError.invalidParameter("account_id must be a UUID")
            }
            expectedMessageID = arguments["expected_message_id"] == nil ? nil : try text("expected_message_id")
            var keys: Set<String> = ["transport", "id", "account_name", "account_id", "expected_message_id"]
            if tool == "move_email" || tool == "copy_email" {
                keys.formUnion(["from_mailbox", "to_mailbox"])
                mailbox = try text("from_mailbox")
                let destination = try text("to_mailbox")
                action = tool == "move_email" ? .move(destination) : .copy(destination)
            } else {
                keys.insert("mailbox")
                mailbox = try text("mailbox")
                switch tool {
                case "mark_read":
                    keys.insert("read")
                    action = .flag(.seen, try boolean("read"))
                case "flag_email":
                    keys.insert("flagged")
                    action = .flag(.flagged, try boolean("flagged"))
                case "delete_email": action = .trash
                default: throw MailError.invalidParameter("This tool does not support IMAP mutations")
                }
            }
            if let receipt = arguments["draft_receipt"] {
                guard case .flag = action, arguments["id"] == nil, expectedMessageID == nil, let accountID,
                      case .object(let fields) = receipt, fields["outcome"] == .string("appended"),
                      Set(fields.keys).isSubset(of: ["outcome", "uid", "uid_validity", "message_id", "mailbox", "notes"]),
                      case .int(let uid)? = fields["uid"], case .int(let validity)? = fields["uid_validity"],
                      let exactUID = UInt32(exactly: uid), let exactGeneration = UInt32(exactly: validity),
                      case .string(let messageID)? = fields["message_id"],
                      case .string(let box)? = fields["mailbox"], box.utf8.elementsEqual(mailbox.utf8),
                      let evidence = LocalIMAPIdentity.draftReceipt(
                        accountID: accountID, mailbox: mailbox, uid: exactUID,
                        uidValidity: exactGeneration, messageID: messageID)
                else {
                    throw MailError.invalidParameter("draft_receipt requires a complete appended receipt, account_id, and matching mailbox. Use it instead of id only for mark_read or flag_email.")
                }
                if let notes = fields["notes"] {
                    guard case .array(let values) = notes, values.allSatisfy({ $0.stringValue != nil }) else {
                        throw MailError.invalidParameter("draft_receipt.notes must be a list of strings")
                    }
                }
                selector = .draft(evidence)
                keys.insert("draft_receipt")
            } else {
                let id = try text("id")
                guard let row = Int(id), row > 0, String(row) == id else {
                    throw MailError.invalidParameter("id must be a positive local message row ID")
                }
                selector = .local(row)
            }
            guard Set(arguments.keys).isSubset(of: keys) else {
                throw MailError.invalidParameter("Unexpected argument for the IMAP operation")
            }
        }

        func account(for identity: LocalIMAPIdentity, config: DirectTransportConfig) throws -> DirectTransportConfig.Account {
            guard let configured = config.account(accountID: accountID, accountName: accountName),
                  DirectTransportConfig.equalIgnoringASCIICase(configured.accountID, identity.accountID),
                  DirectTransportConfig.equalIgnoringASCIICase(configured.address, accountName),
                  identity.mailbox.utf8.elementsEqual(mailbox.utf8) else {
                throw IMAPRefusal("Use the configured account address and the exact source mailbox of that row.")
            }
            if let expectedMessageID, !expectedMessageID.utf8.elementsEqual(identity.messageID.utf8) {
                throw IMAPRefusal("The local Message-ID differs from expected_message_id.")
            }
            return configured
        }
    }

    static func run(tool: String, arguments: [String: Value], reader: EnvelopeIndexReader?,
                    services: DirectTransportServices) async throws -> String {
        let input = try Input(tool: tool, arguments: arguments)
        func identity() throws -> LocalIMAPIdentity {
            switch input.selector {
            case .draft(let receipt): return receipt
            case .local(let rowID):
                guard let reader else {
                    throw IMAPRefusal("The Envelope Index is unavailable. Check Full Disk Access.")
                }
                do {
                    return try reader.localIMAPIdentity(rowID: rowID,
                        storage: URL(fileURLWithPath: EnvelopeIndexReader.mailStoragePath, isDirectory: true))
                } catch let problem as LocalIMAPIdentity.Failure {
                    throw IMAPRefusal(problem.localizedDescription)
                } catch { throw IMAPRefusal("Unable to verify the local identity.") }
            }
        }
        let target = try identity()
        let configURL = services.stateDirectory.appendingPathComponent(DirectTransportConfig.fileName)
        guard let config = try? DirectTransportConfig.load(from: configURL) else {
            throw IMAPRefusal("Direct transport is not configured or its configuration is invalid.")
        }
        let account = try input.account(for: target, config: config)
        let records = SendRecordStore(directory: services.stateDirectory)
        let outcome: IMAPMutationOutcome
        do {
            outcome = try await records.withSubmissionLock {
                guard let password = try services.password(account.address), !password.isEmpty else {
                    throw IMAPRefusal("The configured account has no direct transport credential.")
                }
                let session = try await services.openSession(account, password)
                do {
                    guard let verified = session as? any VerifiedIMAPSession else {
                        throw IMAPRefusal("The session does not support verified mutations.")
                    }
                    let needsDraft: Bool
                    switch input.selector {
                    case .draft:
                        // The lookup's own refusal names its reason (the capability's letter case,
                        // #781) and holds no server data: it is passed on, not replaced below.
                        let drafts: String
                        do { drafts = try await session.draftsMailbox() }
                        catch let refusal as SendDraftRefusal { throw IMAPRefusal(refusal.description) }
                        guard drafts.utf8.elementsEqual(target.mailbox.utf8) else {
                            throw IMAPRefusal("The receipt does not belong to the configured drafts mailbox.")
                        }
                        needsDraft = true
                    case .local: needsDraft = false
                    }
                    let value = try await VerifiedIMAP.perform(input.action, on: target, using: verified,
                                                               requireDraft: needsDraft) {
                        guard try identity() == target else {
                            throw IMAPRefusal("The local message changed during verification.")
                        }
                    }
                    await session.close()
                    return value
                } catch {
                    await session.close()
                    throw error
                }
            }
        } catch let refusal as IMAPRefusal {
            throw refusal
        } catch is SendRecordStore.Busy {
            throw IMAPRefusal("Another direct mail operation is in progress.")
        } catch {
            // No data from a login or a server error is passed to the client.
            throw IMAPRefusal("Cannot open the direct transport session or its lock.")
        }
        // All fields are locally determined and JSON-compatible. A stale local
        // read after a direct operation cannot establish a remote failure.
        var result: [String: Any] = [
            "transport": "imap", "operation": tool,
            "outcome": outcome.rawValue, "local_index_updated": false,
            "note": outcome == .unknown
                ? "Server state is unknown. Do not retry automatically. Check the server before taking further action."
                : "Verified on the server. Mail's local copy reflects its last synchronization."
        ]
        switch input.selector {
        case .local(let rowID): result["id"] = String(rowID)
        case .draft: result["verified_by"] = "draft_receipt"
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: result, options: .sortedKeys), as: UTF8.self)
    }
}
