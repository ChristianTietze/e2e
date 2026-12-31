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
            statusWriter("    hint: verify E2E_SSH_HOST/E2E_SSH_USER/E2E_SSH_PORT, SSH key access, and the options for this host in ~/.ssh/config")
            if config.workerStart?.starts(config.ssh) == true {
                statusWriter("    hint: if the worker is off, `e2e exec` and `e2e ui start` start it")
            }
        }

        // e) worker tools reachable via SSH
        // Why the worker checks for runs are left out, or nil to run them.
        let skipped: String? = if sshPreflight != 0 {
            "(skipped: no SSH connection)"
        } else if config.workerRoot == nil {
            "(skipped: \(ConfigKey.workerRoot.rawValue) not set)"
        } else {
            nil
        }
        let workerTools = [
            ("rsync", "rsync --version", "install rsync on the worker and ensure it is available in non-interactive ssh sessions"),
            ("xcodebuild", "xcodebuild -version", "install Xcode + command line tools on the worker and run `xcodebuild -version` over ssh"),
            ("mise", "mise --version", "install mise on the worker and make sure ssh can resolve it in PATH"),
        ]
        var workerXcode: ProcessRunner.CapturedResult?
        for (tool, remoteCommand, hint) in workerTools {
            if let skipped {
                statusWriter("[-] worker tool reachable: \(tool) \(skipped)")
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

        if let skipped {
            statusWriter("[-] worker bash \(skipped)")
        } else {
            let bash = await safeRunOutput(
                SSHRsync.sshArgs(config: config, remoteCommand: "command -v bash && bash -c 'echo $BASH_VERSION'"), outputRunner: outputRunner
            )
            let lines = bash.stdout.split(whereSeparator: \.isNewline)
            statusWriter(bash.exitCode == 0 && lines.count == 2
                ? "[x] worker bash: \(lines[0]) \(lines[1])" : "[-] worker bash (unknown: no answer)")
        }

        // f) host/worker Xcode version parity
        let hostXcode = await safeRunOutput(["xcodebuild", "-version"], outputRunner: outputRunner)
        if hostXcode.exitCode != 0 {
            hasFailure = true
            statusWriter("[ ] host xcodebuild version readable")
            statusWriter("    hint: run `xcodebuild -version` locally and fix host Xcode installation/selection")
        }

        if let skipped {
            statusWriter("[-] host/worker xcodebuild -version parity \(skipped)")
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

        // g) worker disk space, which never fails the check
        if let skipped {
            statusWriter("[-] worker disk space \(skipped)")
        } else if let workerRoot = config.workerRoot {
            await reportDiskSpace(config: config, workerRoot: workerRoot, outputRunner: outputRunner, statusWriter: statusWriter)
        }

        // h) worker desktop, which only UI tests need, so it never fails the check
        if sshPreflight != 0 {
            statusWriter("[-] worker desktop (skipped: no SSH connection)")
        } else {
            await reportDesktop(config: config, outputRunner: outputRunner, statusWriter: statusWriter)
        }

        return hasFailure ? 1 : 0
    }

    private struct DesktopProblem: Decodable {
        let problem: String
        let hint: String
    }

    private static func reportDesktop(config: E2EConfig, outputRunner: OutputRunner, statusWriter: StatusWriter) async {
        let script = Bundle.module.resourceURL!.appendingPathComponent("UI/desktop.py")
        guard let source = try? String(contentsOf: script, encoding: .utf8) else {
            statusWriter("[-] worker desktop (unknown: \(script.path) is not readable)")
            return
        }
        let command = "python3 -c \(SSHRsync.shellQuote(source + "\nprint(json.dumps(desktop_problems()))"))"
        let result = await safeRunOutput(SSHRsync.sshArgs(config: config, remoteCommand: command), outputRunner: outputRunner)
        guard result.exitCode == 0, let problems = try? JSONDecoder().decode([DesktopProblem].self, from: Data(result.stdout.utf8)) else {
            statusWriter("[-] worker desktop (unknown: no answer from python3 on the worker)")
            return
        }
        if problems.isEmpty {
            statusWriter("[x] worker desktop ready for UI tests")
        }
        for found in problems {
            statusWriter("[!] \(found.problem)")
            statusWriter("    hint: \(found.hint)")
        }
    }

    private static func reportDiskSpace(
        config: E2EConfig, workerRoot: WorkerPath, outputRunner: OutputRunner, statusWriter: StatusWriter
    ) async {
        let df = await safeRunOutput(
            SSHRsync.sshArgs(config: config, remoteCommand: WorkerDisk.dfCommand(workerRoot: workerRoot)), outputRunner: outputRunner
        )
        guard let disk = WorkerDisk(dfOutput: df.stdout) else {
            statusWriter("[-] worker disk space (unknown: df gave no answer)")
            return
        }
        guard disk.isLow else {
            statusWriter("[x] worker disk space: \(disk.summary)")
            return
        }
        statusWriter("[!] worker disk space is low: \(disk.summary)")
        statusWriter("    hint: delete what its owner no longer needs; the largest folders, with the date the folder itself, not a file in it, last changed (files that share blocks count in full):")
        let folders = await safeRunOutput(
            SSHRsync.sshArgs(config: config, remoteCommand: WorkerDisk.largestFoldersCommand(workerRoot: workerRoot)), outputRunner: outputRunner
        )
        for line in WorkerDisk.folderLines(folders.stdout) {
            statusWriter("    \(line)")
        }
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
        case let ConfigLoaderError.retiredKeys(uses):
            return uses.map(\.hint)
        case let configError as ConfigLoaderError:
            return configError.remedies.map { "\($0) and rerun `e2e doctor`" }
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
