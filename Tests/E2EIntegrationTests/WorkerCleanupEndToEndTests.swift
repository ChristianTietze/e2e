import Foundation
import Testing
@testable import e2e

@Suite("Worker cleanup End-to-End")
struct WorkerCleanupEndToEndTests {
    private let e2e: EndToEndHarness
    private let workerRoot: URL
    private let base: URL

    init() throws {
        e2e = try EndToEndHarness()
        base = e2e.hostRoot.deletingLastPathComponent()
        workerRoot = base.appendingPathComponent("workers/project")
        try FileManager.default.createDirectory(at: workerRoot, withIntermediateDirectories: true)
    }

    private var scratchParent: URL { base.appendingPathComponent("e2e-lock-\(getuid())/tmp") }

    private func environment(_ more: [String: String] = [:]) -> [String: String] {
        ["FAKE_EXEC_ON_HOST": "1", "E2E_WORKER_ROOT": workerRoot.path, "E2E_WORKER_OUT": workerRoot.path + "/out"].merging(more) { $1 }
    }

    /// Runs `script` as the project command.
    private func run(
        _ script: String, options: [String] = [], environment more: [String: String] = [:]
    ) async throws -> EndToEndHarness.Result {
        try await e2e.run(["exec"] + options + ["--", "sh", "-c", script], environment: environment(more))
    }

    /// Starts a run of `script` and returns once the script has created `started` in the worker root.
    private func start(_ script: String, options: [String] = [], environment more: [String: String] = [:]) async throws -> EndToEndHarness.Running {
        let running = try e2e.start(["exec"] + options + ["--", "sh", "-c", script], environment: environment(more))
        let started = workerRoot.appendingPathComponent("started").path
        let deadline = Date().addingTimeInterval(30)
        while !FileManager.default.fileExists(atPath: started), Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        return running
    }

    private var scratchFolders: [String] { (try? FileManager.default.contentsOfDirectory(atPath: scratchParent.path)) ?? [] }

    private func written(_ name: String) throws -> String {
        try String(contentsOf: workerRoot.appendingPathComponent(name), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test(arguments: [[], ["--json"]], ["/bin/sh", "/bin/zsh"])
    func `the project command gets an empty private TMPDIR that is gone after the run`(options: [String], shell: String) async throws {
        let result = try await run(
            "echo \"$TMPDIR\" > dir; ls -A \"$TMPDIR\" | wc -l > count; stat -f %Lp \"$TMPDIR\" > mode; mkdir -p \"$TMPDIR/a\"; touch \"$TMPDIR/a/b\"; chmod 500 \"$TMPDIR/a\"; exit 7",
            options: options, environment: ["FAKE_EXEC_SHELL": shell]
        )

        #expect(result.exitCode == (options.isEmpty ? 7 : 0))
        #expect(options.isEmpty || result.stdout.contains(#""projectExitCode":7"#))
        #expect(try written("dir").hasPrefix(scratchParent.path + "/"))
        #expect(try written("count") == "0")
        #expect(try written("mode") == "700")
        #expect(scratchFolders == [])
    }

    @Test(arguments: [[], ["--json"]], ["/bin/sh", "/bin/zsh"])
    func `an interrupted run deletes its TMPDIR`(options: [String], shell: String) async throws {
        let running = try await start(
            "touch \"$TMPDIR/file\"; echo > started; exec sleep 30", options: options, environment: ["FAKE_EXEC_SHELL": shell]
        )
        running.send(SIGINT)
        let result = try await running.finish()

        #expect(result.exitCode == 130)
        #expect(scratchFolders == [])
    }

    @Test(arguments: [[], ["--json"]])
    func `--keep-tmp keeps the folder until the next run`(options: [String]) async throws {
        let kept = try await run("echo hello > \"$TMPDIR/note\"; echo \"$TMPDIR\" > dir", options: options + ["--keep-tmp"])
        let folder = try written("dir")
        let note = try String(contentsOfFile: folder + "/note", encoding: .utf8)
        let next = try await run("ls \"$(dirname \"$TMPDIR\")\" | wc -l > count")

        #expect(kept.exitCode == 0)
        #expect(kept.stderr.contains("[e2e] kept \(folder.dropLast()) on the worker until the next run\n"))
        #expect(!kept.stdout.contains("kept"))
        #expect(note == "hello\n")
        #expect(next.exitCode == 0)
        #expect(try written("count") == "1")
        #expect(!FileManager.default.fileExists(atPath: folder))
    }

    @Test(arguments: [[], ["--json"]])
    func `a run says on stderr when the worker's disk is nearly full`(options: [String]) async throws {
        let low = try await run("echo out; exit 3", options: options, environment: ["FAKE_FREE_GB": "11"])
        let enough = try await run("echo out; exit 3", options: options, environment: ["FAKE_FREE_GB": "50"])

        let line = "[e2e] the worker has 11 GB free of 500 GB; `e2e doctor` lists its largest folders\n"
        #expect(low.stderr.components(separatedBy: line).count == 2)
        #expect(!low.stdout.contains("GB free"))
        #expect(low.exitCode == enough.exitCode)
        #expect(!enough.stderr.contains("GB free"))
    }

    @Test
    func `doctor lists the largest folders next to the worker root when space is low, and still passes`() async throws {
        try FileManager.default.createDirectory(at: workerRoot.appendingPathComponent("../old build"), withIntermediateDirectories: true)
        try Data(count: 60 << 20).write(to: workerRoot.appendingPathComponent("../old build/blob"))

        let low = try await e2e.run(["doctor"], environment: environment(["FAKE_FREE_GB": "11"]))

        #expect(low.exitCode == 0)
        #expect(low.stderr.contains("[!] worker disk space is low: 11 GB free of 500 GB\n    hint: "))
        let folders = low.stderr.split(separator: "\n").filter { $0.contains(" GB  ") }
        #expect(folders.first?.contains(/^    0\.1 GB  \d{4}-\d\d-\d\d  .*\/workers\/old build$/) == true)
        #expect(folders.last?.hasSuffix("/workers/project") == true)
        #expect(FileManager.default.fileExists(atPath: workerRoot.appendingPathComponent("../old build/blob").path))
    }

    @Test(arguments: [[], ["--json"]])
    func `--keep-tmp keeps the folder of an interrupted command that ignores TERM`(options: [String]) async throws {
        let running = try await start("trap '' TERM; echo > started; while :; do sleep 1; done", options: options + ["--keep-tmp"])
        running.send(SIGINT)
        let result = try await running.finish()

        #expect(result.exitCode == 130)
        #expect(scratchFolders.count == 1)
        #expect(result.stderr.contains("[e2e] kept \(scratchParent.path)/\(scratchFolders.first ?? "-") on the worker"))
    }

    @Test(arguments: ["/bin/sh", "/bin/zsh"])
    func `a --json command that ends after its connection was lost leaves no folder and no process`(shell: String) async throws {
        let result = try await run(
            "ps -o pgid= -p $$ > group; echo started >&2; sleep 1", options: ["--json"],
            environment: ["FAKE_EXEC_SHELL": shell, "FAKE_EXEC_CONTROL": "before"]
        )
        let group = try #require(pid_t(try written("group")))
        defer { kill(-group, SIGKILL) }
        let deadline = Date().addingTimeInterval(20)
        while kill(-group, 0) == 0, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }

        #expect(result.exitCode != 0)
        #expect(kill(-group, 0) != 0)
        #expect(scratchFolders == [])
    }

    @Test(arguments: [[], ["--json"]], ["/bin/sh", "/bin/zsh"])
    func `an interrupted command that ignores TERM leaves no folder either`(options: [String], shell: String) async throws {
        let running = try await start(
            "trap '' TERM; touch \"$TMPDIR/file\"; echo > started; while :; do sleep 1; done", options: options, environment: ["FAKE_EXEC_SHELL": shell]
        )
        running.send(SIGINT)
        let result = try await running.finish()

        #expect(result.exitCode == 130)
        #expect(scratchFolders == [])
    }

    @Test(arguments: ["/bin/sh", "/bin/zsh", "/bin/dash"])
    func `a run deletes a killed run's folder, but not that of a command that is still alive`(shell: String) async throws {
        let first = try await start(
            "echo $$ > pid; ps -o pgid= -p $$ > group; echo mine > \"$TMPDIR/file\"; echo \"$TMPDIR\" > dir; echo > started; exec sleep 60",
            environment: ["FAKE_EXEC_SHELL": shell]
        )
        let group = try #require(pid_t(try written("group")))
        defer { kill(-group, SIGKILL) }
        let folder = try written("dir")
        first.send(SIGKILL)
        _ = try await first.finish()

        let whileAlive = try await run("test -d \"$TMPDIR\"", environment: ["FAKE_EXEC_SHELL": shell])
        #expect(whileAlive.exitCode == 0)
        #expect(try String(contentsOfFile: folder + "/file", encoding: .utf8) == "mine\n")

        kill(-group, SIGKILL)
        while kill(-group, 0) == 0 { try await Task.sleep(for: .milliseconds(20)) }
        let afterwards = try await run("true", environment: ["FAKE_EXEC_SHELL": shell])
        #expect(afterwards.exitCode == 0)
        #expect(scratchFolders == [])
    }

    @Test(arguments: [["exit", "3"], ["exec", "sh", "-c", "exit 3"]], ["/bin/sh", "/bin/zsh"])
    func `a shell built-in as project command keeps its exit code and leaves no folder`(command: [String], shell: String) async throws {
        let result = try await e2e.run(["exec", "--"] + command, environment: environment(["FAKE_EXEC_SHELL": shell]))

        #expect(result.exitCode == 3)
        #expect(scratchFolders == [])
    }

    @Test(arguments: [[], ["--json"]], ["", "1"])
    func `nothing is deleted through a symlinked lock folder, and the command still runs`(options: [String], errexit: String) async throws {
        let victim = base.appendingPathComponent("victim/tmp/precious")
        try FileManager.default.createDirectory(at: victim, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: scratchParent.deletingLastPathComponent(), withDestinationURL: base.appendingPathComponent("victim")
        )

        let result = try await run("echo ran > ran", options: options + ["--keep-tmp"], environment: ["FAKE_EXEC_ERREXIT": errexit])

        #expect(result.exitCode == 0)
        #expect(try written("ran") == "ran")
        #expect(result.stderr.contains("[e2e] could not create "))
        #expect(!result.stderr.contains("[e2e] kept "))
        #expect(FileManager.default.fileExists(atPath: victim.path))
    }

    @Test
    func `doctor always lists Derived Data, and follows a symlink to the worker root's parent`() async throws {
        for index in 1...9 {
            try e2e.write(String(repeating: "x", count: 100_000), to: "../workers/other \(index)/blob")
        }
        try e2e.write("", to: "~/Library/Developer/Xcode/DerivedData/App/log")
        let link = base.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: base.appendingPathComponent("workers"))

        let result = try await e2e.run(
            ["doctor"], environment: ["E2E_WORKER_ROOT": link.path + "/project", "FAKE_FREE_GB": "11"]
        )

        let folders = result.stderr.split(separator: "\n").filter { $0.contains(" GB  ") }
        #expect(folders.count == 9)
        #expect(folders.dropLast().allSatisfy { $0.contains("/link/other ") })
        #expect(folders.last?.hasSuffix("/Library/Developer/Xcode/DerivedData") == true)
    }

    @Test(arguments: [("300", 1), ("200", 0)])
    func `space is low only below a fifth of the disk as well, whatever the file system is called`(total: String, lines: Int) async throws {
        let result = try await run("true", environment: ["FAKE_FREE_GB": "49", "FAKE_TOTAL_GB": total, "FAKE_DISK": "//u@h/My Share"])
        let doctor = try await e2e.run(
            ["doctor"], environment: environment(["FAKE_FREE_GB": "49", "FAKE_TOTAL_GB": total, "FAKE_DISK": "//u@h/My Share"])
        )

        #expect(result.stderr.components(separatedBy: "GB free of").count - 1 == lines)
        #expect(doctor.stderr.contains((lines == 1 ? "[!] worker disk space is low" : "[x] worker disk space") + ": 49 GB free of \(total) GB\n"))
    }

    @Test
    func `a volume left mounted in TMPDIR keeps its files, and a hard link's file its mode`() async throws {
        let image = base.appendingPathComponent("image.dmg").path
        let outside = base.appendingPathComponent("outside").path
        let result = try await run("""
            set -e
            hdiutil create -quiet -size 5m -fs HFS+ -volname E2ETest '\(image)'
            hdiutil attach -quiet -nobrowse -mountpoint "$TMPDIR/mnt" '\(image)'
            echo precious > "$TMPDIR/mnt/file"; echo "$TMPDIR" > dir
            echo linked > '\(outside)'; chmod 440 '\(outside)'
            mkdir "$TMPDIR/ro"; ln '\(outside)' "$TMPDIR/ro/link"; chmod 500 "$TMPDIR/ro"
            """)
        let folder = try written("dir")
        let kept = try? String(contentsOfFile: folder + "mnt/file", encoding: .utf8)
        _ = try await ProcessRunner.runCapturingOutput(["hdiutil", "detach", "-force", folder + "mnt"])
        let next = try await run("true")

        #expect(result.exitCode == 0)
        #expect(kept == "precious\n")
        #expect(result.stderr.contains("[e2e] could not delete \(folder.dropLast()) on the worker\n"))
        #expect(try FileManager.default.attributesOfItem(atPath: outside)[.posixPermissions] as? Int == 0o440)
        #expect(!next.stderr.contains("could not delete"))
        #expect(scratchFolders == [])
    }

    @Test
    func `leftovers are found also when ls is forced to use colors`() async throws {
        try FileManager.default.createDirectory(at: scratchParent.appendingPathComponent("dead.99999"), withIntermediateDirectories: true)

        let result = try await run("true", environment: ["CLICOLOR": "1", "CLICOLOR_FORCE": "1", "TERM": "xterm"])

        #expect(result.exitCode == 0)
        #expect(scratchFolders == [])
    }
}
