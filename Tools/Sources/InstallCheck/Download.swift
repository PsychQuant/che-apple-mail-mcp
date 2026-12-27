import Foundation
import ReleaseTools

/// Gets the marketplace manifest of a public GitHub repository with curl, within limits of size and time. Only an answer
/// that settles the matter is an error of the README; every other failure is `uncertain`.
public struct Download {
    /// The total time for all repositories.
    public var deadline = ContinuousClock.now + .seconds(90)
    var curl: ([String], _ seconds: Double) throws(Command.Failure) -> Command.Result = { arguments, seconds throws(Command.Failure) in
        try Command.run(URL(fileURLWithPath: "/usr/bin/env"), ["curl"] + arguments, seconds: seconds)
    }
    var pause: (Double) -> Void = { Thread.sleep(forTimeInterval: $0) }

    public init() {}

    private var remaining: Double { (deadline - ContinuousClock.now) / .seconds(1) }

    public func manifest(of repository: String) throws(Refusal) -> [UInt8] {
        let repository = try Readme.repository(repository)
        guard remaining > 0 else { throw .uncertain("\(repository): total check deadline exceeded") }
        try requireCurl()
        var last = ""
        for attempt in 1...3 {
            let budget = min(10, remaining)
            guard budget > 0 else { throw .uncertain("\(repository): total check deadline exceeded") }
            switch try self.attempt(repository, budget) {
            case .manifest(let manifest): return manifest
            case .failed(let reason): last = reason
            }
            if attempt < 3 { pause(min(Double(attempt), max(0, remaining))) }
        }
        throw .uncertain("\(repository): resolution uncertain after 3 attempts (\(last)); retry without treating this as installed")
    }

    private enum Attempt { case manifest([UInt8]), failed(String) }

    private func attempt(_ repository: String, _ budget: Double) throws(Refusal) -> Attempt {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("install-check-\(UUID().uuidString)")
        let file = folder.appendingPathComponent("manifest.json")
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                      attributes: [.posixPermissions: 0o700]) } catch {
            throw .uncertain("cannot make a temporary folder: \(error.localizedDescription)")
        }
        defer { try? FileManager.default.removeItem(at: folder) }
        let result: Command.Result
        do {
            result = try curl(["--disable", "--silent", "--show-error", "--location", "--max-redirs", "3",
                               "--proto", "=https", "--proto-redir", "=https", "--connect-timeout", "\(min(3, budget))",
                               "--max-time", "\(budget)", "--max-filesize", "\(Readme.maxBytes)", "--output", file.path,
                               "--write-out", "%{http_code}",
                               "https://raw.githubusercontent.com/\(repository)/HEAD/.claude-plugin/marketplace.json"], budget + 2)
        } catch {
            if case .notStarted(let reason) = error { throw .uncertain("\(repository): cannot execute curl: \(reason)") }
            return .failed("request timeout")
        }
        let status = String(decoding: result.output, as: UTF8.self)
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int
        if result.status == 63 || size ?? 0 > Readme.maxBytes { throw .invalid("\(repository): manifest exceeds 1 MiB") }
        if result.status == 0, status == "200" {
            guard let manifest = try? Data(contentsOf: file) else { throw .uncertain("\(repository): response file missing") }
            return .manifest(Array(manifest))
        }
        if status == "404" || status == "410" {
            throw .invalid("\(repository): marketplace manifest HTTP \(status); update README source or restore it")
        }
        if result.status == 0, !["403", "408", "425", "429", "500", "502", "503", "504"].contains(status) {
            throw .invalid("\(repository): unexpected HTTP \(status); marketplace could not be resolved")
        }
        return .failed("HTTP \(status.isEmpty ? "unknown" : status), curl exit \(result.status)")
    }

    /// 8.4.0 is the first that stops a response of unknown length at the size limit.
    /// https://curl.se/docs/manpage.html#--max-filesize
    func requireCurl() throws(Refusal) {
        let needed = "curl >= 8.4.0 is required"
        let result: Command.Result
        do { result = try curl(["--disable", "--version"], 2) } catch { throw .uncertain("\(needed); version check unavailable") }
        let answer = String(decoding: result.output, as: UTF8.self).prefixMatch(of: /curl ([0-9]+)\.([0-9]+)\.([0-9]+)(?!\w)/)
        let version = answer.map { [$0.1, $0.2, $0.3].compactMap { Int($0) } } ?? []
        guard result.status == 0, version.count == 3, !version.lexicographicallyPrecedes([8, 4, 0]) else {
            throw .uncertain("\(needed) for a bounded unknown-length response; update curl")
        }
    }
}

extension InstallCheck {
    /// Reads a file of at most 1 MiB. A link, a pipe or a device is refused without waiting for it.
    public static func document(at path: String, _ label: String) throws(Refusal) -> [UInt8] {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else {
            if errno == ENOENT { throw .invalid("\(label) is missing") }
            throw .uncertain("cannot open \(label): \(String(cString: strerror(errno)))")
        }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw .invalid("\(label) must be a regular file") }
        let data: Data
        do { data = try file.read(upToCount: Readme.maxBytes + 1) ?? Data() } catch {
            throw .uncertain("cannot read \(label): \(error.localizedDescription)")
        }
        guard data.count <= Readme.maxBytes else { throw .invalid("\(label) exceeds 1 MiB") }
        return Array(data)
    }
}
