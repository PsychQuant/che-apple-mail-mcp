import Foundation
import Synchronization
import Testing
@testable import InstallCheck
import ReleaseTools

struct DownloadTests {
    enum Answer { case http(Int, [UInt8] = [], exit: Int32 = 0), timeout }

    /// Gets a manifest from a curl that gives these answers in turn, and returns how many were not used.
    private func download(_ answers: [Answer], version: String = "curl 8.4.0 fixture\n",
                          deadline: Duration = .seconds(40)) -> (Result<[UInt8], Refusal>, unused: Int) {
        var answers = answers, download = Download()
        download.deadline = .now + deadline
        download.pause = { _ in }
        download.curl = { arguments, seconds throws(Command.Failure) in
            #expect(arguments.first == "--disable")
            if arguments.contains("--version") { return Command.Result(status: 0, output: Array(version.utf8)) }
            #expect(arguments.contains("--max-time") && arguments.contains("--proto-redir") && seconds <= 12)
            guard case .http(let status, let body, let exit) = answers.removeFirst() else { throw .timedOut }
            let file = arguments[arguments.firstIndex(of: "--output")! + 1]
            let folder = URL(fileURLWithPath: file).deletingLastPathComponent().path
            #expect((try? FileManager.default.attributesOfItem(atPath: folder))?[.posixPermissions] as? Int == 0o700)
            #expect(throws: Never.self) { try Data(body).write(to: URL(fileURLWithPath: file)) }
            return Command.Result(status: exit, output: Array("\(status)".utf8))
        }
        let result = Result { () throws(Refusal) in try download.manifest(of: "other/aggregator") }
        return (result, answers.count)
    }

    @Test func `A temporary failure is tried again`() {
        let (result, unused) = download([.http(503), .http(200, manifest())])
        #expect(result == .success(manifest()) && unused == 0)
    }

    @Test(arguments: [404, 410, 301]) func `An answer that settles it is not`(_ status: Int) {
        let (result, unused) = download([.http(status), .http(200, manifest())])
        guard case .failure(.invalid) = result else { Issue.record("\(result)"); return }
        #expect(unused == 1)
    }

    // spectra-scenario: install-instruction-check / What could not be found out is no pass / A network that fails
    @Test func `Rate limits and timeouts stay uncertain after three attempts`() {
        for answer in [Answer.http(429), .timeout, .http(0, exit: 28)] {
            let (result, unused) = download([answer, answer, answer, .http(200, manifest())])
            guard case .failure(.uncertain) = result else { Issue.record("\(result)"); continue }
            #expect(unused == 1)
        }
    }

    @Test func `A response over the limit is refused`() {
        for answer in [Answer.http(200, Array(repeating: 0x20, count: Readme.maxBytes + 1)), .http(200, exit: 63)] {
            guard case .failure(.invalid) = download([answer]).0 else { Issue.record("accepted"); continue }
        }
    }

    @Test func `No request after the deadline, and none with an older curl`() {
        guard case (.failure(.uncertain), 1) = download([.http(200, manifest())], deadline: .zero) else { Issue.record("asked"); return }
        for version in ["curl 8.4.0-DEV (x)", "curl 8.12.1 x", "curl 10.0.0"] {
            #expect(download([.http(200, manifest())], version: version).0 == .success(manifest()), "\(version)")
        }
        for version in ["curl 8.3.0 x", "curl 7.88.1 x", "curl 8.4 x", "curl 8.4.0x", "unknown", ""] {
            guard case (.failure(.uncertain), 1) = download([.http(200, manifest())], version: version) else { Issue.record("asked"); continue }
        }
    }

    /// The real curl against a server that never states a length: it must stop at the limit.
    @Test(.enabled(if: (try? Download().requireCurl()) != nil, "needs curl 8.4.0 or later"))
    func `curl stops a response of unknown length`() throws {
        let server = try EndlessServer()
        let largest = Mutex(0)
        var download = Download()
        let curl = download.curl
        download.curl = { arguments, seconds throws(Command.Failure) in
            if arguments.contains("--version") { return try curl(arguments, seconds) }
            // The check itself allows only https to GitHub. Only the address and the protocol change here.
            var arguments = arguments.map { $0 == "=https" ? "=http" : $0 }
            arguments[arguments.count - 1] = "http://127.0.0.1:\(server.port)/manifest"
            let result = try curl(arguments, seconds)
            #expect(result.status == 63)
            let file = arguments[arguments.firstIndex(of: "--output")! + 1]
            largest.withLock { $0 = ((try? FileManager.default.attributesOfItem(atPath: file))?[.size] as? Int) ?? 0 }
            return result
        }
        #expect { try download.manifest(of: "other/aggregator") } throws: { if case Refusal.invalid = $0 { true } else { false } }
        #expect(largest.withLock { $0 } <= Readme.maxBytes)
    }
}

/// Answers one HTTP request with chunks, 4 MiB in all, and states no length.
private struct EndlessServer {
    let port: UInt16
    struct NoSocket: Error {}

    init() throws {
        #if canImport(Darwin)
        let stream = SOCK_STREAM
        #else
        let stream = Int32(SOCK_STREAM.rawValue)
        #endif
        let listener = socket(AF_INET, stream, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isOpen = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, size) == 0 && listen(listener, 1) == 0 && getsockname(listener, $0, &size) == 0
            }
        }
        guard isOpen else { throw NoSocket() }
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread {
            let client = accept(listener, nil, nil)
            let chunk = "4000\r\n\(String(repeating: "x", count: 0x4000))\r\n"
            var ignore: Int32 = 1
            #if canImport(Darwin)
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &ignore, socklen_t(MemoryLayout<Int32>.size))
            let flags: Int32 = 0
            #else
            let flags = Int32(MSG_NOSIGNAL)
            #endif
            for text in ["HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n"] + Array(repeating: chunk, count: 256) {
                if text.withCString({ send(client, $0, text.utf8.count, flags) }) < 0 { break }
            }
            close(client)
            close(listener)
        }
    }
}
