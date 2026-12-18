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
    }
    let outcome: Outcome
    let stdout: Data
    let stderr: Data
}

/// The process group being supervised, for the signal handler (0 when none). Globals, touched before
/// the handlers are installed, so the handler never runs their lazy initialisation.
nonisolated(unsafe) var installCheckGroup: pid_t = 0
nonisolated(unsafe) var installCheckCancelled: Int32 = 0

private func installCheckSignalHandler(_ signal: Int32) {
    installCheckCancelled = 1
    let group = installCheckGroup
    if group > 0 {
        _ = kill(-group, SIGKILL)
        _exit(130)
    }
}

/// #817 — runs one other install with `posix_spawn` in a new process group (the kernel creates it, so
/// there is no window in which the group does not exist), standard input from `/dev/null`, standard
/// output and standard error in new files capped while written (`RLIMIT_FSIZE`, inherited by the
/// child), and a deadline on the monotonic clock computed before the spawn.
///
/// The group is killed when the leader's exit is observed, at the deadline, and on INT/TERM/HUP/ALRM/QUIT
/// (a signal that arrives before the group exists is acted on as soon as the group is known). The
/// leader stays unreaped until its group has been signalled, so the group number cannot be reused.
enum InstallSupervisor {

    static func installSignalHandlers() {
        installCheckGroup = 0
        installCheckCancelled = 0
        // SIGALRM: an outer `alarm` survives the exec of this binary (the plugin command uses one); SIGQUIT
        // too, so no signal that ends this process by default leaves a running group behind.
        for signalNumber in [SIGINT, SIGTERM, SIGHUP, SIGALRM, SIGQUIT] {
            signal(signalNumber, installCheckSignalHandler)
        }
    }

    /// Ends the process when a signal arrived while no group was running.
    static func exitIfCancelled() {
        if installCheckCancelled != 0 { _exit(130) }
    }

    static func run(path: String, arguments: [String], timeout: TimeInterval, outputCap: Int = 65_536,
                    precheck: () -> Bool) -> SupervisedRun {
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(timeout * 1_000_000_000)
        exitIfCancelled()
        guard let folder = makePrivateFolder() else {
            return SupervisedRun(outcome: .spawnFailed("no temporary folder"), stdout: Data(), stderr: Data())
        }
        defer { removeFolder(folder) }
        let outPath = folder + "/stdout"
        let errPath = folder + "/stderr"
        guard precheck() else { return SupervisedRun(outcome: .changed, stdout: Data(), stderr: Data()) }

        let spawned = spawn(path: path, arguments: arguments, outPath: outPath, errPath: errPath, cap: outputCap)
        guard case .success(let pid) = spawned else {
            if case .failure(let failure) = spawned {
                return SupervisedRun(outcome: .spawnFailed(failure.message), stdout: Data(), stderr: Data())
            }
            return SupervisedRun(outcome: .spawnFailed("unknown"), stdout: Data(), stderr: Data())
        }
        installCheckGroup = pid
        if installCheckCancelled != 0 { _ = kill(-pid, SIGKILL); _exit(130) }

        var timedOut = false
        while true {
            var info = siginfo_t()
            if waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT) == 0, info.si_pid != 0 { break }
            let now = DispatchTime.now().uptimeNanoseconds
            if now >= deadline { timedOut = true; break }
            usleep(useconds_t(min(5_000, (deadline - now) / 1_000)))
        }
        // Leader still unreaped here: the group number is ours, so the whole group can be signalled.
        _ = kill(-pid, SIGKILL)
        let status = reapWithoutBlocking(pid)
        installCheckGroup = 0
        exitIfCancelled()

        let outcome: SupervisedRun.Outcome
        if timedOut { outcome = .timedOut }
        else if let status {
            let signalNumber = status & 0x7f
            outcome = signalNumber == 0 ? .exited((status >> 8) & 0xff) : .signaled(signalNumber)
        } else { outcome = .timedOut }
        return SupervisedRun(outcome: outcome, stdout: readCapped(outPath, cap: outputCap),
                             stderr: readCapped(errPath, cap: outputCap))
    }

    // MARK: Spawn

    private struct SpawnError: Error { let message: String }

    private static func spawn(path: String, arguments: [String], outPath: String, errPath: String,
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
        let create = O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW
        let configured =
            posix_spawn_file_actions_addopen(&fileActions, 0, "/dev/null", O_RDONLY, 0) == 0
            && posix_spawn_file_actions_addopen(&fileActions, 1, outPath, create, 0o600) == 0
            && posix_spawn_file_actions_addopen(&fileActions, 2, errPath, create, 0o600) == 0
            && posix_spawnattr_setpgroup(&attributes, 0) == 0
            && posix_spawnattr_setsigdefault(&attributes, &allSignals) == 0
            && posix_spawnattr_setsigmask(&attributes, &noSignals) == 0
            && posix_spawnattr_setflags(&attributes, Int16(flags)) == 0
        guard configured else { return .failure(SpawnError(message: "could not configure the spawn")) }

        let argv = cStrings([path] + arguments)
        defer { freeCStrings(argv) }
        let envp = cStrings(["PATH=/usr/bin:/bin:/usr/sbin:/sbin", "HOME=\(NSHomeDirectory())"])
        defer { freeCStrings(envp) }

        // The child inherits the file size limit, so its output is capped while it is written.
        var previous = rlimit()
        let haveLimit = getrlimit(RLIMIT_FSIZE, &previous) == 0
        if haveLimit {
            var capped = previous
            capped.rlim_cur = min(previous.rlim_max, rlim_t(cap))
            _ = setrlimit(RLIMIT_FSIZE, &capped)
        }
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, path, &fileActions, &attributes, argv, envp)
        if haveLimit { _ = setrlimit(RLIMIT_FSIZE, &previous) }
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

    // MARK: Files

    private static func makePrivateFolder() -> String? {
        guard case .success(let base) = resolvedPath(NSTemporaryDirectory()) else { return nil }
        var template = Array((base + "/check-installs.XXXXXX").utf8CString)
        guard let made = mkdtemp(&template) else { return nil }
        return String(cString: made)
    }

    private static func removeFolder(_ folder: String) {
        for name in ["stdout", "stderr"] { unlink(folder + "/" + name) }
        rmdir(folder)
    }

    private static func readCapped(_ path: String, cap: Int) -> Data {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return Data() }
        defer { close(fd) }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while data.count < cap {
            let count = Darwin.read(fd, &buffer, min(buffer.count, cap - data.count))
            if count <= 0 { break }
            data.append(contentsOf: buffer[0..<count])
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
