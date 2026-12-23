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

/// Signal handling has one owner. The handled signals are ignored at the process level and delivered to
/// dispatch sources on one serial queue; their handler takes `supervisorLock`, kills the published group (if
/// any) and exits with status 130. The supervisor holds the same lock while it checks the deadline, spawns
/// and publishes the group, while it observes the leader, and while it kills the group and takes the number
/// back, so a handler can never act on a group number that is being published or that was already taken
/// back. Capture setup and the recheck do filesystem work and run without the lock. A handler cannot
/// interrupt the `posix_spawn` call itself: it waits for it to return, then kills the new group.
private let supervisorLock = NSLock()
nonisolated(unsafe) private var supervisedGroup: pid_t = 0
nonisolated(unsafe) private var signalSources: [DispatchSourceSignal] = []

/// #817 — runs one other install with `posix_spawn` in a new process group (the kernel creates it, so
/// there is no window in which the group does not exist), standard input from `/dev/null`, standard
/// output and standard error in files the parent created, unlinked and keeps open (nothing is left on
/// disk and nothing is reopened by path), a soft file-size limit of 64 KiB inherited by the child, and a
/// deadline on the monotonic clock computed before the spawn.
///
/// The group is killed when the leader's exit is observed, at the deadline, and on INT/TERM/HUP/ALRM/QUIT,
/// which end the check with status 130 (after the group is killed when one is running); other signals keep
/// their default action.
enum InstallSupervisor {
    static let handledSignals = [SIGINT, SIGTERM, SIGHUP, SIGALRM, SIGQUIT]
    /// How many children this process has started; tests use it to show that nothing was started.
    nonisolated(unsafe) static var spawnCount = 0

    static func installSignalHandlers() {
        // An ignored SIGCHLD inherited from the caller would let children be reaped automatically, and the
        // leader would no longer pin the group number.
        signal(SIGCHLD, SIG_DFL)
        let queue = DispatchQueue(label: "che-apple-mail-mcp.install-check.signals")
        for signalNumber in handledSignals {
            // The source is registered first and the signal ignored only after the registration has
            // completed, so no signal falls into a gap where it is neither delivered nor acted on (until
            // then it keeps its default action, which ends the process before any child exists).
            // Children get every signal back at its default (POSIX_SPAWN_SETSIGDEF).
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: queue)
            let registered = DispatchSemaphore(value: 0)
            source.setRegistrationHandler { registered.signal() }
            source.setEventHandler { cancel() }
            source.resume()
            registered.wait()
            signal(signalNumber, SIG_IGN)
            signalSources.append(source)
        }
    }

    /// Kills the published group, if any, and ends the process. The lock is never released.
    private static func cancel() -> Never {
        supervisorLock.lock()
        let group = supervisedGroup
        if group > 0 { _ = kill(-group, SIGKILL) }
        _exit(130)
    }

    static func run(path: String, arguments: [String], timeout: TimeInterval, outputCap: Int = 65_536,
                    captureBase: String? = nil, precheck: () -> Bool) -> SupervisedRun {
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(timeout * 1_000_000_000)
        func none(_ outcome: SupervisedRun.Outcome) -> SupervisedRun {
            SupervisedRun(outcome: outcome, stdout: Data(), stderr: Data())
        }
        guard let (outFd, errFd) = makeCaptureFiles(base: captureBase) else { return none(.spawnFailed("no capture files")) }
        defer { close(outFd); close(errFd) }

        let spawned = spawn(path: path, arguments: arguments, outFd: outFd, errFd: errFd, cap: outputCap,
                            deadline: deadline, precheck: precheck)
        let pid: pid_t
        switch spawned {
        case .started(let started): pid = started
        case .changed: return none(.changed)
        case .pastDeadline: return none(.timedOut)
        case .failed(let message): return none(.spawnFailed(message))
        }

        var timedOut = false
        var lost: String?
        var observed: SupervisedRun.Outcome?
        while true {
            var info = siginfo_t()
            var exited = false
            // The observation is made under the lock; when the leader can no longer be waited for, the
            // group number is taken back in the same critical section, so a handler never signals it.
            supervisorLock.lock()
            let polled = waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT)
            let pollError = errno
            // The clock is sampled with the observation, so an exit seen in time is not called a timeout.
            let now = DispatchTime.now().uptimeNanoseconds
            if polled == 0 {
                exited = info.si_pid != 0
                if exited {
                    // The outcome is the one observed here; reaping later cannot turn it into a timeout.
                    observed = info.si_code == CLD_EXITED ? .exited(info.si_status) : .signaled(info.si_status)
                }
            } else if pollError != EINTR {
                lost = "could not wait for the binary: \(errnoDescription(pollError))"
                supervisedGroup = 0
            }
            supervisorLock.unlock()
            if lost != nil { break }
            // The deadline comes first: an exit observed after it is a timeout.
            if now >= deadline { timedOut = true; break }
            if exited { break }
            usleep(useconds_t(min(5_000, (deadline - now) / 1_000)))
        }
        if let lost {
            // The leader no longer pins the group number (taken back above), so the group is not signalled.
            return SupervisedRun(outcome: .lost(lost), stdout: readCapped(outFd, cap: outputCap),
                                 stderr: readCapped(errFd, cap: outputCap))
        }
        // Leader still unreaped: the group number is ours. Kill the group and take the number back, then reap.
        supervisorLock.lock()
        _ = kill(-pid, SIGKILL)
        supervisedGroup = 0
        supervisorLock.unlock()
        let status = reapWithoutBlocking(pid)

        let outcome: SupervisedRun.Outcome
        if timedOut { outcome = .timedOut }
        else if let observed { outcome = observed }
        else if let status {
            let signalNumber = status & 0x7f
            outcome = signalNumber == 0 ? .exited((status >> 8) & 0xff) : .signaled(signalNumber)
        } else { outcome = .timedOut }
        return SupervisedRun(outcome: outcome, stdout: readCapped(outFd, cap: outputCap),
                             stderr: readCapped(errFd, cap: outputCap))
    }

    // MARK: Spawn

    private enum Spawned {
        case started(pid_t)
        case changed
        case pastDeadline
        case failed(String)
    }

    /// Prepares the spawn, checks the install again (`precheck`, outside the lock: it does filesystem work,
    /// and a signal handler must never wait on it), then checks the deadline under the lock right before
    /// `posix_spawn`.
    private static func spawn(path: String, arguments: [String], outFd: Int32, errFd: Int32,
                              cap: Int, deadline: UInt64, precheck: () -> Bool) -> Spawned {
        var fileActions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&fileActions) == 0 else { return .failed("file actions") }
        defer { posix_spawn_file_actions_destroy(&fileActions) }
        guard posix_spawnattr_init(&attributes) == 0 else { return .failed("attributes") }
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
        guard configured else { return .failed("could not configure the spawn") }
        // #772: the install is judged for its own grants, which is what its report is for, and a file found
        // on disk never runs with the grants of this binary. Without the call it is not run.
        guard OwnGrants.disclaim(&attributes) else {
            return .failed("this macOS cannot run it under its own permissions")
        }

        let argv = cStrings([path] + arguments)
        defer { freeCStrings(argv) }
        let envp = cStrings(["PATH=/usr/bin:/bin:/usr/sbin:/sbin", "HOME=\(InstallCheck.homeFolder())"])
        defer { freeCStrings(envp) }

        // The child inherits the soft file-size limit, so its output is capped while it is written. A
        // stricter inherited limit is kept; a limit that cannot be read or set means no run.
        var previous = rlimit()
        guard getrlimit(RLIMIT_FSIZE, &previous) == 0 else {
            return .failed("could not read the file-size limit: \(errnoDescription(errno))")
        }
        var capped = previous
        capped.rlim_cur = min(previous.rlim_cur, previous.rlim_max, rlim_t(cap))
        guard setrlimit(RLIMIT_FSIZE, &capped) == 0 else {
            return .failed("could not set the file-size limit: \(errnoDescription(errno))")
        }
        var pid: pid_t = 0
        guard precheck() else {
            _ = setrlimit(RLIMIT_FSIZE, &previous)
            return .changed
        }
        supervisorLock.lock()
        guard DispatchTime.now().uptimeNanoseconds < deadline else {
            supervisorLock.unlock()
            _ = setrlimit(RLIMIT_FSIZE, &previous)
            return .pastDeadline
        }
        let rc = posix_spawn(&pid, path, &fileActions, &attributes, argv, envp)
        if rc == 0 { supervisedGroup = pid; spawnCount += 1 }
        supervisorLock.unlock()
        _ = setrlimit(RLIMIT_FSIZE, &previous)
        guard rc == 0 else { return .failed(String(cString: strerror(rc))) }
        return .started(pid)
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

    /// Two new files in a private folder, opened for reading and writing on descriptors above 2 (a caller
    /// that closed a standard descriptor must not let a capture file take its number), then unlinked with
    /// the folder. Done under the lock, so a signal cannot end the process with the files still named.
    private static func makeCaptureFiles(base requestedBase: String?) -> (Int32, Int32)? {
        // Not under the lock: this is filesystem work, and a signal handler must never wait on it. A signal
        // here ends the check at once and can leave the private capture folder behind, with the empty
        // capture files when it arrives between creating and unlinking them.
        guard case .success(let base) = resolvedPath(requestedBase ?? NSTemporaryDirectory()) else { return nil }
        var template = Array((base + "/check-installs.XXXXXX").utf8CString)
        guard let made = mkdtemp(&template) else { return nil }
        let folder = String(cString: made)
        // The files are created and removed through the folder's descriptor, and only the ones created here
        // are removed.
        let folderFd = open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folderFd >= 0 else { rmdir(folder); return nil }
        defer { close(folderFd) }
        let flags = O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC
        // Whether a file was created is taken from `openat`, not from moving its descriptor above 2, so a
        // file is unlinked even when the move fails.
        let rawOut = openat(folderFd, "stdout", flags, 0o600)
        let rawErr = openat(folderFd, "stderr", flags, 0o600)
        let outFd = aboveStandard(rawOut)
        let errFd = aboveStandard(rawErr)
        // The files must be gone from disk before a child writes to them; any removal that fails means no run.
        // Each removal is attempted on its own, so one failure does not leave the others behind.
        let removedOut = rawOut < 0 || unlinkat(folderFd, "stdout", 0) == 0
        let removedErr = rawErr < 0 || unlinkat(folderFd, "stderr", 0) == 0
        let removedFolder = rmdir(folder) == 0
        let removed = removedOut && removedErr && removedFolder
        guard outFd >= 0, errFd >= 0, removed else {
            if outFd >= 0 { close(outFd) }
            if errFd >= 0 { close(errFd) }
            return nil
        }
        return (outFd, errFd)
    }

    /// The descriptor moved to a number above 2 (close-on-exec kept); -1 stays -1.
    private static func aboveStandard(_ fd: Int32) -> Int32 {
        guard fd >= 0, fd <= 2 else { return fd }
        let moved = fcntl(fd, F_DUPFD_CLOEXEC, 3)
        close(fd)
        return moved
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
