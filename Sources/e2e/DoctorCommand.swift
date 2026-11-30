import Foundation

enum DoctorCommand {
    typealias ExitRunner = ([String]) async throws -> Int32
    typealias OutputRunner = ([String]) async throws -> ProcessRunner.CapturedResult
    typealias StatusWriter = (String) -> Void
    typealias ToolLookup = (_ tool: String, _ environment: [String: String]) -> Bool

    static func run(
        config: E2EConfig,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        toolLookup: ToolLookup = isToolAvailable,
        exitRunner: ExitRunner = ProcessRunner.run,
        outputRunner: OutputRunner = ProcessRunner.runCapturingOutput,
        statusWriter: StatusWriter = defaultStatusWriter
    ) async -> Int32 {
        var hasFailure = false

        // a) Config already loaded and validated by CLI.
        statusWriter("[x] config loaded")

        // b) local tool presence
        for tool in ["ssh", "rsync", "xcodebuild"] {
            if toolLookup(tool, environment) {
                statusWriter("[x] host tool present: \(tool)")
            } else {
                hasFailure = true
                statusWriter("[ ] host tool missing: \(tool)")
                statusWriter("    hint: install \(tool) and ensure it is on PATH before running e2e doctor")
            }
        }

        // c) host rsync --mkpath support
        let hostRsyncResult = await safeRunOutput(["rsync", "--mkpath", "--version"], outputRunner: outputRunner)
        if hostRsyncResult.exitCode == 0 {
            statusWriter("[x] host rsync supports --mkpath")
        } else {
            hasFailure = true
            statusWriter("[ ] host rsync does not support --mkpath")
            statusWriter("    hint: upgrade rsync (for example: brew install rsync) and ensure the newer binary is first on PATH")
        }

        // d) SSH connectivity
        let sshPreflight = await safeRunExit(SSHRsync.preflightArgs(config: config), exitRunner: exitRunner)
        if sshPreflight == 0 {
            statusWriter("[x] ssh reaches the worker")
        } else {
            hasFailure = true
            statusWriter("[ ] ssh reaches the worker")
            statusWriter("    hint: verify E2E_SSH_HOST/E2E_SSH_USER/E2E_SSH_PORT, SSH key access, and E2E_SSH_OPTS")
        }

        // e) worker tools reachable via SSH
        let skippedNoSSH = "(skipped: no SSH connection)"
        let workerTools = [
            ("rsync", "rsync --version", "install rsync on the worker and ensure it is available in non-interactive ssh sessions"),
            ("xcodebuild", "xcodebuild -version", "install Xcode + command line tools on the worker and run `xcodebuild -version` over ssh"),
            ("mise", "mise --version", "install mise on the worker and make sure ssh can resolve it in PATH"),
        ]
        var workerXcode: ProcessRunner.CapturedResult?
        for (tool, remoteCommand, hint) in workerTools {
            guard sshPreflight == 0 else {
                statusWriter("[-] worker tool reachable: \(tool) \(skippedNoSSH)")
                continue
            }
            let result = await safeRunOutput(
                SSHRsync.sshArgs(config: config, remoteCommand: remoteCommand),
                outputRunner: outputRunner
            )
            if tool == "xcodebuild" {
                workerXcode = result
            }
            if result.exitCode == 0 {
                statusWriter("[x] worker tool reachable: \(tool)")
            } else {
                hasFailure = true
                statusWriter("[ ] worker tool reachable: \(tool)")
                statusWriter("    hint: \(hint)")
            }
        }

        // f) host/worker Xcode version parity
        let hostXcode = await safeRunOutput(["xcodebuild", "-version"], outputRunner: outputRunner)
        if hostXcode.exitCode != 0 {
            hasFailure = true
            statusWriter("[ ] host xcodebuild version readable")
            statusWriter("    hint: run `xcodebuild -version` locally and fix host Xcode installation/selection")
        }

        if sshPreflight != 0 {
            statusWriter("[-] host/worker xcodebuild -version parity \(skippedNoSSH)")
        } else if hostXcode.exitCode == 0, let workerXcode, workerXcode.exitCode == 0 {
            let hostVersion = normalizedVersionOutput(hostXcode.stdout)
            let workerVersion = normalizedVersionOutput(workerXcode.stdout)
            if hostVersion == workerVersion {
                statusWriter("[x] host/worker xcodebuild -version parity")
            } else {
                hasFailure = true
                statusWriter("[ ] host/worker xcodebuild -version parity")
                statusWriter("    hint: align host and worker Xcode versions so `xcodebuild -version` output matches exactly")
                statusWriter("    host: \(singleLine(hostVersion))")
                statusWriter("    worker: \(singleLine(workerVersion))")
            }
        } else {
            hasFailure = true
            statusWriter("[ ] host/worker xcodebuild -version parity")
            statusWriter("    hint: fix xcodebuild reachability on both host and worker, then rerun doctor")
        }

        return hasFailure ? 1 : 0
    }

    static func reportConfigLoadFailure(_ error: Error, statusWriter: StatusWriter = defaultStatusWriter) {
        statusWriter("[ ] config loaded")
        for hint in configHints(for: error) {
            statusWriter("    hint: \(hint)")
        }
    }

    private static func safeRunExit(_ command: [String], exitRunner: ExitRunner) async -> Int32 {
        do {
            return try await exitRunner(command)
        } catch {
            return 1
        }
    }

    private static func safeRunOutput(_ command: [String], outputRunner: OutputRunner) async -> ProcessRunner.CapturedResult {
        do {
            return try await outputRunner(command)
        } catch {
            return ProcessRunner.CapturedResult(exitCode: 1, stdout: "", stderr: "\(error)")
        }
    }

    private static func isToolAvailable(_ tool: String, environment: [String: String]) -> Bool {
        let path = environment["PATH"] ?? ""
        let fileManager = FileManager.default

        for rawDirectory in path.split(separator: ":", omittingEmptySubsequences: true) {
            let directory = String(rawDirectory)
            let candidate = NSString(string: directory).appendingPathComponent(tool)
            if fileManager.isExecutableFile(atPath: candidate) {
                return true
            }
        }
        return false
    }

    private static func normalizedVersionOutput(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func singleLine(_ value: String) -> String {
        value.replacingOccurrences(of: "\n", with: " | ")
    }

    private static func configHints(for error: Error) -> [String] {
        switch error {
        case let configError as ConfigLoaderError:
            switch configError {
            case let .missingRequiredKey(key):
                return ["set \(key.rawValue) in env or --env-file and rerun `e2e doctor`"]
            case let .invalidInteger(key, value):
                return ["set \(key.rawValue) to a valid integer (current: '\(value)') and rerun `e2e doctor`"]
            case let .invalidBoolean(key, value):
                return ["set \(key.rawValue) to 1/0 or true/false (current: '\(value)') and rerun `e2e doctor`"]
            case let .outOfRange(key, value, allowed):
                return ["set \(key.rawValue) to \(allowed.integerDescription) (current: '\(value)') and rerun `e2e doctor`"]
            case let .invalidLockName(value):
                return ["set E2E_LOCK_NAME to \(LockName.requirement) (current: '\(value)') and rerun `e2e doctor`"]
            case let .retiredKeys(uses):
                return uses.map(\.hint)
            case let .historyOverlapsHostOut(history, hostOut):
                return ["set E2E_HISTORY_DIR and E2E_HOST_OUT so that neither lies inside the other, since each pull overwrites host out (current: E2E_HISTORY_DIR '\(history.path)', E2E_HOST_OUT '\(hostOut.path)') and rerun `e2e doctor`"]
            }
        case let usageError as CLI.UsageError:
            if usageError.message.hasPrefix("E2E_HOST_ROOT does not exist") {
                return ["set E2E_HOST_ROOT to an existing local directory and rerun `e2e doctor`"]
            }
            return [usageError.message]
        default:
            return [error.localizedDescription]
        }
    }

    private static func defaultStatusWriter(_ line: String) {
        fputs("\(line)\n", stderr)
    }
}
