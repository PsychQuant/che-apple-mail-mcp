import CryptoKit
import Foundation

/// What a captured mail holds, without rendering it.
struct Report: Codable, Equatable {
    var schemaVersion = 2   // 1 was the Python helper, whose fingerprints differ
    let sourceSHA256: String
    let contentSHA256: String
    let partCount: Int
    let warnings: [HTMLRisks]
    var status = "pending_client_review"
    var clientRenderVerified = false

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version", sourceSHA256 = "source_sha256", contentSHA256 = "content_sha256"
        case partCount = "part_count", warnings, status, clientRenderVerified = "client_render_verified"
    }

    init(mail: [UInt8]) throws {
        guard mail.count <= CaptureFile.maxBytes else { throw Unavailable("source exceeds 16 MiB") }
        let message = try Part(mail: mail), parts = message.all
        var risks: Set<HTMLRisks> = []
        for part in parts where part.type.value == "text/html" {
            guard case .data(let bytes) = part.content else { continue }
            risks.formUnion(HTMLRisks.found(in: try Charset.decode(bytes, part.type.parameters["charset"] ?? "us-ascii")))
        }
        sourceSHA256 = SHA256.hex(mail)
        contentSHA256 = SHA256.hex(Array(try JSONEncoder.canonical.encode(Fingerprint(message, isEmbedded: false))))
        partCount = parts.count
        warnings = risks.sorted { $0.rawValue < $1.rawValue }
    }
}

/// What two copies of a mail must share. The delivery headers, multipart boundaries and transfer encodings are left out:
/// servers change them on the way.
private struct Fingerprint: Encodable {
    let type: String
    let typeParameters: [String: String]
    let disposition: String?
    let dispositionParameters: [String: String]
    let related: [String]
    /// Only of a mail inside a mail: the reader sees them. Those read above are left out.
    var messageHeaders: [[String]]?
    var children: [Fingerprint]?
    var decodedSHA256: String?
    var decodedBytes: Int?

    init(_ part: Part, isEmbedded: Bool) {
        type = part.type.value
        typeParameters = part.type.parameters.filter { $0.key != "boundary" || !part.type.value.hasPrefix("multipart/") }
        disposition = part.disposition?.value
        dispositionParameters = part.disposition?.parameters ?? [:]
        related = ["content-id", "content-location", "content-base", "content-language"].map(part.value)
        if isEmbedded {
            messageHeaders = part.headers.filter { !["content-type", "content-transfer-encoding", "content-disposition"].contains($0.name) }
                .map { [$0.name, $0.value] }
        }
        switch part.content {
        case .parts(let parts): children = parts.map { Fingerprint($0, isEmbedded: false) }
        case .message(let message): children = [Fingerprint(message, isEmbedded: true)]
        case .data(let bytes): (decodedSHA256, decodedBytes) = (SHA256.hex(bytes), bytes.count)
        }
    }
}

struct Comparison: Encodable {
    enum Status: String, Encodable {
        case sourceChanged = "source_changed", contentDiffers = "content_differs", ready = "ready_for_client_review"
    }

    let schemaVersion = 2
    let status: Status
    let snapshotMatches: Bool
    let contentMatches: Bool
    let clientRenderVerified = false
    let sourceSHA256: String
    let currentSHA256: String
    let receivedSHA256: String
    let warnings: [HTMLRisks]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version", status, snapshotMatches = "snapshot_matches", contentMatches = "content_matches"
        case clientRenderVerified = "client_render_verified", sourceSHA256 = "source_sha256", currentSHA256 = "current_sha256"
        case receivedSHA256 = "received_sha256", warnings
    }
}

enum Review {
    /// Keeps the captured bytes and their report in a new private directory.
    static func prepare(source: String, output: String) throws -> Report {
        let mail = try CaptureFile.read(source), report = try Report(mail: mail)
        let bundle = try PrivateDirectory(creating: output)
        try bundle.write(mail, to: "source.eml")
        // The report comes last: a bundle without it cannot be compared.
        try bundle.write(Array(try JSONEncoder.canonical.encode(report)) + [0x0A], to: "review.json")
        try bundle.synchronize()
        return report
    }

    /// Compares files the caller captured. It says nothing about the mail that is in Mail now, or how a client shows it.
    static func compare(bundle: String, current: String, received: String) throws -> Comparison {
        let expected = try Report(mail: CaptureFile.read(bundle + "/source.eml"))
        // `prepare` wrote these exact bytes, so nothing less than the same bytes will do.
        guard try CaptureFile.read(bundle + "/review.json") == Array(JSONEncoder.canonical.encode(expected)) + [0x0A] else {
            throw Unavailable("review bundle integrity mismatch, or a bundle of an earlier version: prepare a new one")
        }
        let current = try Report(mail: CaptureFile.read(current)), received = try Report(mail: CaptureFile.read(received))
        let sameSource = current.sourceSHA256 == expected.sourceSHA256, sameContent = received.contentSHA256 == expected.contentSHA256
        return Comparison(
            status: !sameSource ? .sourceChanged : !sameContent ? .contentDiffers : .ready,
            snapshotMatches: sameSource, contentMatches: sameContent,
            sourceSHA256: expected.sourceSHA256, currentSHA256: current.sourceSHA256, receivedSHA256: received.sourceSHA256,
            warnings: Set(expected.warnings + received.warnings).sorted { $0.rawValue < $1.rawValue })
    }
}

extension SHA256 {
    static func hex(_ bytes: [UInt8]) -> String { hash(data: bytes).map { String(format: "%02x", $0) }.joined() }
}

extension JSONEncoder {
    static var canonical: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}
