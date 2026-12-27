import Foundation
import Testing
@testable import e2e

@Suite("Command Rendering")
struct CommandRenderSuite {
    private let inlineExcludeConfig: RunConfig
    private let excludeFileConfig: RunConfig

    init() throws {
        inlineExcludeConfig = try Self.runConfig(["E2E_RSYNC_EXCLUDES": ".git, .build, DerivedData"])
        excludeFileConfig = try Self.runConfig(["E2E_RSYNC_EXCLUDE_FILE": "e2e/excludes.rsync"])
    }

    private static func config(_ overrides: [String: String] = [:]) throws -> E2EConfig {
        try loadedConfig([
            "E2E_SSH_PORT": "2202",
            "E2E_SSH_OPTS": "-o BatchMode=yes -o StrictHostKeyChecking=no",
            "E2E_WORKER_ROOT": "/Users/builder/project's",
            "E2E_WORKER_OUT": "/Users/builder/project's/out",
            "E2E_RSYNC_OPTS": "-az --delete --mkpath --checksum",
        ].merging(overrides) { _, override in override })
    }

    private static func runConfig(_ overrides: [String: String] = [:]) throws -> RunConfig {
        try RunConfig(config(overrides))
    }

    @Test
    func `it renders ssh preflight args`() {
        #expect(SSHRsync.preflightArgs(config: inlineExcludeConfig.base) == [
            "ssh",
            "-p",
            "2202",
            "-o",
            "ConnectTimeout=5",
            "-o",
            "BatchMode=yes",
            "-o",
            "StrictHostKeyChecking=no",
            "builder@vm.local",
            "echo ok"
        ])
    }

    @Test
    func `it renders sync args with comma-separated exclude patterns`() {
        #expect(SSHRsync.syncArgs(config: inlineExcludeConfig) == [
            "rsync",
            "--exclude",
            "/e2e-history",
            "--exclude",
            "/out",
            "-az",
            "--delete",
            "--mkpath",
            "--checksum",
            "--exclude",
            "/e2e-history",
            "--exclude",
            "/out",
            "--exclude",
            ".git",
            "--exclude",
            ".build",
            "--exclude",
            "DerivedData",
            "-e",
            "ssh -p 2202 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=no",
            "/host/project/",
            "builder@vm.local:/Users/builder/project's/"
        ])
    }

    @Test
    func `it renders sync args with exclude file`() {
        #expect(SSHRsync.syncArgs(config: excludeFileConfig) == [
            "rsync",
            "--exclude",
            "/e2e-history",
            "--exclude",
            "/out",
            "-az",
            "--delete",
            "--mkpath",
            "--checksum",
            "--exclude",
            "/e2e-history",
            "--exclude",
            "/out",
            "--exclude-from",
            "/work/e2e/excludes.rsync",
            "-e",
            "ssh -p 2202 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=no",
            "/host/project/",
            "builder@vm.local:/Users/builder/project's/"
        ])
    }

    @Test
    func `sync and pull name each directory with one trailing slash`() throws {
        let config = try Self.runConfig([
            "E2E_HOST_ROOT": "/host/project/",
            "E2E_WORKER_ROOT": "/worker/project/",
            "E2E_WORKER_OUT": "/worker/project/out",
            "E2E_HOST_OUT": "/host/out/./",
        ])

        #expect(SSHRsync.syncArgs(config: config).suffix(2) == ["/host/project/", "builder@vm.local:/worker/project/"])
        #expect(SSHRsync.pullArgs(config: config).suffix(2) == ["builder@vm.local:/worker/project/out/", "/host/out/"])
    }

    @Test
    func `it renders clear ssh command with single quote escaping`() {
        #expect(SSHRsync.clearArgs(config: inlineExcludeConfig) == [
            "ssh",
            "-p",
            "2202",
            "-o",
            "ConnectTimeout=5",
            "-o",
            "BatchMode=yes",
            "-o",
            "StrictHostKeyChecking=no",
            "builder@vm.local",
            "rm -rf '/Users/builder/project'\\''s/out' && mkdir -p '/Users/builder/project'\\''s/out'"
        ])
    }

    @Test
    func `it renders execute ssh command with single quote escaping`() {
        let argv = SSHRsync.executeArgs(config: inlineExcludeConfig, projectCommand: ["echo", "it's", "done"], runID: "487edce1", keepTmp: false)

        #expect(argv.dropLast() == [
            "ssh", "-p", "2202", "-o", "ConnectTimeout=5", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=no", "builder@vm.local",
        ])
        #expect(argv.last?.hasPrefix(
            "cd '/Users/builder/project'\\''s' && { echo '487edce1' $$ > \"/tmp/e2e-lock-$(id -u)/c4d6575fb3d1e856.execute\" || :; } 2>/dev/null && { "
        ) == true)
        #expect(argv.last?.contains("(trap ':' TERM; 'echo' 'it'\\''s' 'done')") == true)
    }

    @Test(arguments: [
        ("/host/project/logs/history", ["--exclude", "/logs/history"]),
        ("/host/kept", []),
        ("/host/project-history", []),
    ])
    func `sync leaves out the history only when it lies inside the host root`(history: String, excludes: [String]) throws {
        let args = SSHRsync.syncArgs(config: try Self.runConfig(["E2E_HISTORY_DIR": history, "E2E_WORKER_OUT": "/worker/out"]))

        #expect(args.dropFirst().dropLast(4) == excludes + ["-az", "--delete", "--mkpath", "--checksum"] + excludes)
    }

    @Test(arguments: [
        ("/host/project/e2e-out", ["--exclude", "/e2e-out"]),
        ("/host/project/build/out", ["--exclude", "/build/out"]),
        ("/host/project", []),
        ("/host/out", []),
        ("/host/project-out", []),
    ])
    func `sync leaves out host out only when it lies strictly inside the host root`(hostOut: String, excludes: [String]) throws {
        let args = SSHRsync.syncArgs(config: try Self.runConfig([
            "E2E_HOST_OUT": hostOut, "E2E_HISTORY_DIR": "/host/history", "E2E_WORKER_OUT": "/worker/out",
        ]))

        #expect(args.dropFirst().dropLast(4) == excludes + ["-az", "--delete", "--mkpath", "--checksum"] + excludes)
    }

    @Test(arguments: [
        ("/w/project", "/w/project/out", ["--exclude", "/out"]),
        ("/w/project/", "/w/project//build/./out/", ["--exclude", "/build/out"]),
        ("work", "work/out", ["--exclude", "/out"]),
        ("/w/../project", "/w/../project/out", ["--exclude", "/out"]),
        ("/w/project", "/w/project/link/../out", []),
        ("/w/project", "/w/project/", []),
        ("/w/project", "/w/project-out", []),
        ("/w/project", "/w/out", []),
        ("/w/project", "w/project/out", []),
    ])
    func `sync leaves out worker out only when its path as written lies strictly inside the worker root`(
        workerRoot: String, workerOut: String, excludes: [String]
    ) throws {
        let args = SSHRsync.syncArgs(config: try Self.runConfig([
            "E2E_WORKER_ROOT": workerRoot, "E2E_WORKER_OUT": workerOut, "E2E_HISTORY_DIR": "/host/history",
        ]))

        #expect(args.dropFirst().dropLast(4) == excludes + ["-az", "--delete", "--mkpath", "--checksum"] + excludes)
    }

    @Test(arguments: [
        ("/Users/runner/work/project", "2ab71d1e1f381b99"),
        ("/Users/runner/work/project/", "2ab71d1e1f381b99"),
        ("/Users/runner//work/project//", "2ab71d1e1f381b99"),
        ("/", "8a5edab282632443"),
    ])
    func `the worker root's file name ignores repeated or trailing slashes`(workerRoot: String, digest: String) throws {
        #expect(WorkerLock.fileName(workerRoot: WorkerPath(path: workerRoot)) == digest)
    }

    @Test(arguments: ["/Users/runner/work/project", "/Users/runner/work/other"])
    func `every run locks the one screen lock file, whatever its worker root`(workerRoot: String) throws {
        let script = try #require(WorkerLock.args(config: try Self.config(), claim: .run(WorkerPath(path: workerRoot)), holder: "h").last)

        #expect(script.contains("; f=\"$d/screen\"; /usr/bin/lockf -k -s -t 0 \"$f.lock\" "))
    }

    @Test(arguments: [
        (WorkerLock.Claim.run(WorkerPath(path: "/Users/runner/work/project")), "run on /Users/runner/work/project since now"),
        (.hold(reason: "recording"), "hold for recording since now"),
        (.hold(reason: nil), "hold since now"),
    ])
    func `the screen's holder says who took it`(claim: WorkerLock.Claim, record: String) throws {
        #expect(WorkerLock.holderRecord(claim, holder: "since now") == record)
    }

    @Test
    func `the lock holder waits for heartbeats on stdin under bash, and gives up after the timeout`() throws {
        let claim = WorkerLock.Claim.run(WorkerPath(path: "/Users/runner/work/project"))

        let script = WorkerLock.args(config: try Self.config(), claim: claim, holder: "since now from host mymac", liveness: .init(timeoutSeconds: 7)).last

        #expect(script == #"umask 077; d=/tmp/e2e-lock-$(id -u); mkdir -p "$d" || exit 1; f="$d/screen"; /usr/bin/lockf -k -s -t 0 "$f.lock" /bin/bash -c 'printf "%s\n" "$1" > "$0.holder"; echo locked; while IFS= read -r -t 7 _; do :; done' "$f" 'run on /Users/runner/work/project since now from host mymac'; s=$?; if [ $s -eq 75 ]; then cat "$f.holder" 2>/dev/null; fi; exit $s"#)
    }

    @Test
    func `the host sends heartbeats three times per lock timeout`() {
        #expect(WorkerLock.Liveness.standard.timeoutSeconds == 30)
        #expect(WorkerLock.Liveness.standard.heartbeatInterval == 10)
    }

    @Test
    func `pull copies worker out whole, whatever the exclude patterns`() {
        let expected = [
            "rsync",
            "-az",
            "--delete",
            "--mkpath",
            "--checksum",
            "-e",
            "ssh -p 2202 -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=no",
            "builder@vm.local:/Users/builder/project's/out/",
            "/host/out/"
        ]
        #expect(SSHRsync.pullArgs(config: inlineExcludeConfig) == expected)
        #expect(SSHRsync.pullArgs(config: excludeFileConfig) == expected)
    }

    @Test
    func `a quoted ssh option value stays one ssh argument`() throws {
        let config = try Self.config(["E2E_SSH_OPTS": "-o 'ProxyCommand=ssh -W %h:%p jump'"])

        #expect(SSHRsync.preflightArgs(config: config) == [
            "ssh", "-p", "2202", "-o", "ConnectTimeout=5", "-o", "ProxyCommand=ssh -W %h:%p jump", "builder@vm.local", "echo ok"
        ])
    }

    @Test(arguments: [
        ("-o 'ProxyCommand=ssh -W %h:%p jump'", "ProxyCommand=ssh -W %h:%p jump"),
        (#"-o "User=it's""#, "User=it's"),
        (#"-o 'RemoteCommand=echo "hi"'"#, #"RemoteCommand=echo "hi""#),
        (#"-o 'IdentityFile=C:\keys\vm'"#, #"IdentityFile=C:\keys\vm"#),
        ("-o 'SetEnv=A=1\tB=2'", "SetEnv=A=1\tB=2"),
        (#"-o LocalCommand=echo\ \'it\'\'s\'\ \"x\ y\""#, #"LocalCommand=echo 'it''s' "x y""#),
    ])
    func `rsync passes every ssh option word to ssh unchanged`(sshOpts: String, value: String) throws {
        let args = SSHRsync.syncArgs(config: try Self.runConfig(["E2E_SSH_OPTS": sshOpts]))
        let remoteShell = try #require(args.firstIndex(of: "-e").map { args[$0 + 1] })
        let rsyncs = Self.installedRsyncs()
        try #require(!rsyncs.isEmpty)

        for rsync in rsyncs {
            let received = try sshArguments(rsync: rsync, remoteShell: remoteShell)
            #expect(received.map { Array($0.prefix(6)) } == ["-p", "2202", "-o", "ConnectTimeout=5", "-o", value], "\(rsync)")
        }
    }

    @Test(arguments: [
        ["rsync", "-e", "ssh -p 22", "/a b/", "u@h:/c/"],
        ["ssh", "u@h", "cd '/Users/builder/project'\''s' && 'echo' 'ok'"],
        ["echo", "it's \"$HOME\" `x` !"],
        ["echo", ""],
        ["echo", "=ls", "a=b", "--opt==ls", "="],
        ["echo", "~", "#x", "^a", "{a,b}", "*", "[x]", "a;b", "a&b", "%1"],
    ], [["/bin/sh"], ["/bin/bash", "--norc"], ["/bin/zsh", "-f"]])
    func `rendered command reads back as the same argv in every shell it may be pasted into`(argv: [String], shell: [String]) throws {
        #expect(try shellWords(ShellWords(argv).line, shell: shell) == argv)
    }

    @Test(arguments: [["/bin/sh"], ["/bin/bash", "--norc"], ["/bin/zsh", "-f"]])
    func `the worker's shell enters the worker root and passes the project command's words unchanged`(shell: [String]) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("it's a root; \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let words = ["it's", "a b", "=ls", "$HOME", "`x`", "semi;colon", "*", ""]
        let config = try Self.runConfig(["E2E_WORKER_ROOT": root.path])
        let command = try #require(SSHRsync.executeArgs(
            config: config, projectCommand: ["sh", "-c", #"printf '%s\0' "$(basename "$PWD")" "$@""#, "sh"] + words, runID: "487edce1", keepTmp: false
        ).last).replacingOccurrences(of: WorkerLock.directory, with: "/nonexistent")

        #expect(try output(of: shell + ["-c", command]) == [root.lastPathComponent] + words)
    }

    /// macOS's openrsync and the rsync first on `PATH`, when installed.
    private static func installedRsyncs() -> [String] {
        let onPath = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map { "\($0)/rsync" }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
        return Array(Set(["/usr/bin/rsync", onPath].compactMap { $0 }))
            .filter { FileManager.default.isExecutableFile(atPath: $0) }
            .sorted()
    }

    /// The arguments `rsync` passes to `ssh` when it runs `remoteShell`, recorded by a stand-in `ssh` on `PATH`; `nil` when rsync never starts it.
    private func sshArguments(rsync: String, remoteShell: String) throws -> [String]? {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let ssh = directory.appendingPathComponent("ssh")
        try "#!/bin/sh\nprintf '%s\\0' \"$@\" > \"$0.argv\"\nexit 1\n".write(to: ssh, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ssh.path)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: rsync)
        process.currentDirectoryURL = directory
        process.arguments = ["-e", remoteShell, directory.path + "/", "u@h:/unused/"]
        process.environment = ["PATH": directory.path + ":/usr/bin:/bin"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()

        guard let recorded = try? String(contentsOf: directory.appendingPathComponent("ssh.argv"), encoding: .utf8) else {
            return nil
        }
        return recorded.split(separator: "\0", omittingEmptySubsequences: false).dropLast().map(String.init)
    }

    /// The words `shell` splits `line` into, quotes and escapes resolved.
    private func shellWords(_ line: String, shell: [String]) throws -> [String] {
        try output(of: shell + ["-c", "printf '%s\\0' " + line])
    }

    /// The NUL-terminated words `command` prints when run from `/`.
    private func output(of command: [String]) throws -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command[0])
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.arguments = Array(command.dropFirst())
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return Array(output.components(separatedBy: "\0").dropLast())
    }
}
