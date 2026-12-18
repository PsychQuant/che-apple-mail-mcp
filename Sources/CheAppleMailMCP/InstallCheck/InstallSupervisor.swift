import Darwin
import Foundation

/// #817 — the result of one supervised run.
struct SupervisedRun: Equatable {
    enum Outcome: Equatable {
        case exited(Int32)
        case signaled(Int32)
        case timedOut
        /// The precheck found a different file than the one resolved; nothing was started.
        case changed
        case spawnFailed(String)
        /// The child could no longer be waited for, so its group was not signalled.
        case lost(String)
    }
    let outcome: Outcome
    let stdout: Data
    let stderr: Data
}

/// Signal state, shared with the handler. Globals touched (initialised) by `installSignalHandlers` before
/// any handler is installed, so the handler only loads and stores plain integers.
/// - `installCheckGroup`: the process group being supervised, or 0. It is published only while the leader
///   is unreaped (so the number cannot be reused) and cleared before the leader is reaped.
/// - `installCheckSpawning`: 1 between the start of `posix_spawn` and the publication of the group.
/// - `installCheckCancelled`: set by a signal that arrived while `installCheckSpawning` was 1.
nonisolated(unsafe) var installCheckGroup: pid_t = 0
nonisolated(unsafe) var installCheckSpawning: Int32 = 0
nonisolated(unsafe) var installCheckCancelled: Int32 = 0

private func installCheckSignalHandler(_ signal: Int32) {
    let group = installCheckGroup
    if group > 0 {
        _ = kill(-group, SIGKILL)
        _exit(130)
    }
    if installCheckSpawning == 0 { _exit(130) }
    installCheckCancelled = 1
}

/// #817 — runs one other install with `posix_spawn` in a new process group (the kernel creates it, so
/// there is no window in which the group does not exist), standard input from `/dev/null`, standard
/// output and standard error in files the parent created, unlinked and keeps open (nothing is left on
/// disk and nothing is reopened by path), a soft file-size limit of 64 KiB inherited by the child, and a
/// deadline on the monotonic clock computed before the spawn.
///
/// The group is killed when the leader's exit is observed, at the deadline, and on INT/TERM/HUP/ALRM/QUIT.
/// Those five signals end the check at once when no child is running, and as soon as the group is known
/// when one is being started; other signals keep their default action.
enum InstallSupervisor {
    static let handledSignals = [SIGINT, SIGTERM, SIGHUP, SIGALRM, SIGQUIT]
    /// How many children this process has started; tests use it to show that nothing was started.
    nonisolated(unsafe) static var spawnCount = 0

    static func installSignalHandlers() {
        installCheckGroup = 0
        installCheckSpawning = 0
        installCheckCancelled = 0
        for signalNumber in handledSignals { signal(signalNumber, installCheckSignalHandler) }
        // An ignored SIGCHLD inherited from the caller would let children be reaped automatically, and the
        // leader would no longer pin the group number.
        signal(SIGCHLD, SIG_DFL)
    }

    static func run(path: String, arguments: [String], timeout: TimeInterval, outputCap: Int = 65_536,
                    precheck: () -> Bool) -> SupervisedRun {
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(timeout * 1_000_000_000)
        func none(_ outcome: SupervisedRun.Outcome) -> SupervisedRun {
            SupervisedRun(outcome: outcome, stdout: Data(), stderr: Data())
        }
        guard let (outFd, errFd) = makeCaptureFiles() else { return none(.spawnFailed("no capture files")) }
        defer { close(outFd); close(errFd) }
        guard precheck() else { return none(.changed) }
        guard DispatchTime.now().uptimeNanoseconds < deadline else { return none(.timedOut) }

        let spawned = spawn(path: path, arguments: arguments, outFd: outFd, errFd: errFd, cap: outputCap)
        guard case .success(let pid) = spawned else {
            if case .failure(let failure) = spawned { return none(.spawnFailed(failure.message)) }
            return none(.spawnFailed("unknown"))
        }

        var timedOut = false
        var lost: String?
        while true {
            var info = siginfo_t()
            if waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT) == 0 {
                if info.si_pid != 0 { break }
            } else if errno != EINTR {
                lost = "could not wait for the binary: \(errnoDescription(errno))"
                break
            }
            let now = DispatchTime.now().uptimeNanoseconds
            if now >= deadline { timedOut = true; break }
            usleep(useconds_t(min(5_000, (deadline - now) / 1_000)))
        }
        if let lost {
            // The leader no longer pins the group number, so the group is not signalled.
            installCheckGroup = 0
            return SupervisedRun(outcome: .lost(lost), stdout: readCapped(outFd, cap: outputCap),
                                 stderr: readCapped(errFd, cap: outputCap))
        }
        // Leader still unreaped: the group number is ours. Kill the group, stop publishing it, then reap.
        _ = kill(-pid, SIGKILL)
        installCheckGroup = 0
        let status = reapWithoutBlocking(pid)

        let outcome: SupervisedRun.Outcome
        if timedOut { outcome = .timedOut }
        else if let status {
            let signalNumber = status & 0x7f
            outcome = signalNumber == 0 ? .exited((status >> 8) & 0xff) : .signaled(signalNumber)
        } else { outcome = .timedOut }
        return SupervisedRun(outcome: outcome, stdout: readCapped(outFd, cap: outputCap),
                             stderr: readCapped(errFd, cap: outputCap))
    }

    // MARK: Spawn

    private struct SpawnError: Error { let message: String }

    private static func spawn(path: String, arguments: [String], outFd: Int32, errFd: Int32,
                              cap: Int) -> Result<pid_t, SpawnError> {
        var fileActions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&fileActions) == 0 else { return .failure(SpawnError(message: "file actions")) }
        defer { posix_spawn_file_actions_destroy(&fileActions) }
        guard posix_spawnattr_init(&attributes) == 0 else { return .failure(SpawnError(message: "attributes")) }
        defer { posix_spawnattr_destroy(&attributes) }

        var allSignals = sigset_t()
        sigfillset(&allSignals)
        sigdelset(&allSignals, SIGKILL)
        sigdelset(&allSignals, SIGSTOP)
        var noSignals = sigset_t()
        sigemptyset(&noSignals)
        let flags = POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_CLOEXEC_DEFAULT
        let configured =
            posix_spawn_file_actions_addopen(&fileActions, 0, "/dev/null", O_RDONLY, 0) == 0
            && posix_spawn_file_actions_adddup2(&fileActions, outFd, 1) == 0
            && posix_spawn_file_actions_adddup2(&fileActions, errFd, 2) == 0
            && posix_spawnattr_setpgroup(&attributes, 0) == 0
            && posix_spawnattr_setsigdefault(&attributes, &allSignals) == 0
            && posix_spawnattr_setsigmask(&attributes, &noSignals) == 0
            && posix_spawnattr_setflags(&attributes, Int16(flags)) == 0
        guard configured else { return .failure(SpawnError(message: "could not configure the spawn")) }

        let argv = cStrings([path] + arguments)
        defer { freeCStrings(argv) }
        let envp = cStrings(["PATH=/usr/bin:/bin:/usr/sbin:/sbin", "HOME=\(NSHomeDirectory())"])
        defer { freeCStrings(envp) }

        // The child inherits the soft file-size limit, so its output is capped while it is written. A
        // stricter inherited limit is kept; a limit that cannot be read or set means no run.
        var previous = rlimit()
        guard getrlimit(RLIMIT_FSIZE, &previous) == 0 else {
            return .failure(SpawnError(message: "could not read the file-size limit: \(errnoDescription(errno))"))
        }
        var capped = previous
        capped.rlim_cur = min(previous.rlim_cur, previous.rlim_max, rlim_t(cap))
        guard setrlimit(RLIMIT_FSIZE, &capped) == 0 else {
            return .failure(SpawnError(message: "could not set the file-size limit: \(errnoDescription(errno))"))
        }
        var pid: pid_t = 0
        installCheckSpawning = 1
        let rc = posix_spawn(&pid, path, &fileActions, &attributes, argv, envp)
        if rc == 0 { installCheckGroup = pid; spawnCount += 1 }
        installCheckSpawning = 0
        _ = setrlimit(RLIMIT_FSIZE, &previous)
        if installCheckCancelled != 0 {
            if rc == 0 { _ = kill(-pid, SIGKILL) }
            _exit(130)
        }
        guard rc == 0 else { return .failure(SpawnError(message: String(cString: strerror(rc)))) }
        return .success(pid)
    }

    /// Reaps the killed leader, waiting at most about a second; a leader stuck in the kernel is handed to
    /// a background thread instead of blocking the check. Returns its wait status, or nil.
    private static func reapWithoutBlocking(_ pid: pid_t) -> Int32? {
        var status: Int32 = 0
        for _ in 0..<200 {
            let reaped = waitpid(pid, &status, WNOHANG)
            if reaped == pid { return status }
            if reaped < 0, errno != EINTR { return nil }
            usleep(5_000)
        }
        Thread.detachNewThread { var ignored: Int32 = 0; while waitpid(pid, &ignored, 0) < 0, errno == EINTR {} }
        return nil
    }

    // MARK: Capture

    /// Two new files in a private folder, opened for reading and writing, then unlinked with the folder.
    private static func makeCaptureFiles() -> (Int32, Int32)? {
        guard case .success(let base) = resolvedPath(NSTemporaryDirectory()) else { return nil }
        var template = Array((base + "/check-installs.XXXXXX").utf8CString)
        guard let made = mkdtemp(&template) else { return nil }
        let folder = String(cString: made)
        let flags = O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC
        let outFd = open(folder + "/stdout", flags, 0o600)
        let errFd = open(folder + "/stderr", flags, 0o600)
        unlink(folder + "/stdout")
        unlink(folder + "/stderr")
        rmdir(folder)
        guard outFd >= 0, errFd >= 0 else {
            if outFd >= 0 { close(outFd) }
            if errFd >= 0 { close(errFd) }
            return nil
        }
        return (outFd, errFd)
    }

    private static func readCapped(_ fd: Int32, cap: Int) -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        var offset: off_t = 0
        while data.count < cap {
            let count = pread(fd, &buffer, min(buffer.count, cap - data.count), offset)
            if count < 0, errno == EINTR { continue }
            if count <= 0 { break }
            data.append(contentsOf: buffer[0..<count])
            offset += off_t(count)
        }
        return data
    }
}

private func cStrings(_ strings: [String]) -> UnsafeMutablePointer<UnsafeMutablePointer<CChar>?> {
    let array = UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>.allocate(capacity: strings.count + 1)
    for (index, string) in strings.enumerated() { array[index] = strdup(string) }
    array[strings.count] = nil
    return array
}

private func freeCStrings(_ array: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) {
    var index = 0
    while let item = array[index] { free(item); index += 1 }
    array.deallocate()
}
