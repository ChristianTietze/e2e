import Foundation
import Testing
@testable import e2e

@Suite("Usage End-to-End")
struct UsageEndToEndTests {
    private let e2e: EndToEndHarness

    init() throws {
        e2e = try EndToEndHarness()
    }

    private func usage(_ arguments: [String] = [], in directory: URL? = nil) async throws -> EndToEndHarness.Result {
        try await e2e.run(["usage"] + arguments, unset: EndToEndHarness.defaultKeys + ["HOME"], in: directory)
    }

    @Test
    func `prints the guidance without a project and without connecting`() async throws {
        let result = try await usage()

        #expect(result.exitCode == 0)
        #expect(result.stderr == "")
        #expect(result.stdout.hasPrefix("e2e \(Version.current)\nproject config: none; `e2e init` creates it\n\n# "))
        #expect(result.fakeCalls == [])
        #expect(result.stdout.split(separator: "\n").filter { $0.hasPrefix("## ") } == [
            "## Running tests", "## Driving the UI", "## Where results are kept", "## Sharing the screen", "## Upgrading",
        ])
    }

    @Test
    func `names the project file and the installed version from a subdirectory, whatever the config says`() async throws {
        try e2e.write("E2E_VERSION=not a version\nE2E_GUEST_ROOT=/w\n", to: "e2e/project.env")
        try e2e.write("", to: "sub/file")

        let result = try await usage(in: e2e.hostRoot.appendingPathComponent("sub"))

        #expect(result.exitCode == 0)
        #expect(result.stderr == "")
        #expect(result.stdout.hasPrefix(
            "e2e \(Version.current)\nproject config: \(try e2e.workingDirectory())/e2e/project.env\n\n"
        ))
    }

    @Test
    func `other arguments are usage errors`() async throws {
        let result = try await usage(["ui"])

        #expect(result.exitCode == 2)
        #expect(result.stderr.hasPrefix("error: usage does not accept arguments\n"))
        #expect(result.stdout == "")
    }

    @Test
    func `--help lists usage and changelog and gives the upgrade steps`() async throws {
        let result = try await e2e.run(["--help"])

        #expect(result.stderr.contains("\n  usage "))
        #expect(result.stderr.contains("\n  changelog [options] "))
        #expect(result.stderr.contains(
            "after an upgrade, in each project: run `e2e changelog`, update the project's scripts and agent\n"
                + "instructions, then run `e2e changelog --done`."
        ))
    }

    @Test
    func `every command and flag in the guidance is accepted`() async throws {
        let guidance = try await usage().stdout
        let commands = Self.commands(in: guidance)
        var knownFlags: Set<String> = []
        try e2e.write("", to: "e2e/setup.sh")

        #expect(commands.count > 30)
        for command in commands {
            let words = command.split(separator: " ").map { Self.placeholders[String($0)] ?? String($0) }
            let arguments = Array(words.dropFirst())

            let result = try await e2e.run(arguments, environment: ["E2E_VERSION": "\(Version.current)"])
            #expect(result.exitCode != 2, "\(command): \(result.stderr)")
            #expect(!result.stderr.contains("error: unknown"), "\(command): \(result.stderr)")

            // The worker parses `ui start`'s flags, so a run against the fake ssh accepts any: each must be in a help text.
            let flags = arguments.prefix { $0 != "--" }.filter { $0.hasPrefix("-") && $0 != "-h" && $0 != "--help" }
            var help = ""
            for helpArguments in Self.helpCommands(for: arguments) {
                help += try await e2e.run(helpArguments).stderr
            }
            let helpFlags = Self.longAndShortFlags(in: help)
            knownFlags.formUnion(helpFlags)
            for flag in flags {
                #expect(helpFlags.contains(flag), "\(command): \(flag) is in no help text")
            }
        }

        // Spans such as `click --text` name a flag without a command line to run.
        for span in Self.code(in: guidance).spans where !span.hasPrefix("e2e ") {
            for flag in Self.longAndShortFlags(in: span) where flag.hasPrefix("--") {
                #expect(knownFlags.contains(flag), "`\(span)`: \(flag) is in no help text")
            }
        }
    }

    @Test(arguments: [
        (build: 0, tests: 0, passed: "2", exit: Int32(0)),
        (build: 0, tests: 65, passed: "2", exit: 65),
        (build: 0, tests: 0, passed: "0", exit: 1),
        (build: 0, tests: 0, passed: "", exit: 1),
        (build: 70, tests: 0, passed: "2", exit: 70),
    ])
    func `the recipe exits with xcodebuild's status, and nonzero when no test passed`(
        build: Int, tests: Int, passed: String, exit: Int32
    ) async throws {
        let guidance = try await usage().stdout
        let recipe = try #require(guidance.firstMatch(of: /```sh\n(?<script>#!\/bin\/sh\n[\s\S]*?)```/)).script
        try e2e.write(String(recipe), to: "e2e/test.sh")
        try tool("xcodebuild", "case $1 in build-for-testing) exit \(build) ;; esac\nexit \(tests)")
        try tool("xcrun", passed.isEmpty ? "exit 1" : "echo '{\"passedTests\": \(passed)}'")
        // Stands for `e2e exec -- sh e2e/test.sh --on-worker`: runs the command here.
        try tool("e2e", "shift 2\nexec \"$@\"")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [e2e.hostRoot.appendingPathComponent("e2e/test.sh").path]
        process.environment = ["PATH": "\(e2e.hostRoot.appendingPathComponent("tools").path):/usr/bin:/bin", "TMPDIR": e2e.home.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()

        #expect(process.terminationStatus == exit)
    }

    @Test
    func `the guidance ignores every folder the recipe writes on the host`() async throws {
        let guidance = try await usage().stdout
        let instruction = try #require(guidance.firstMatch(of: /add (?<entries>.*) to `\.gitignore`/)).entries
        let ignored = instruction.matches(of: /`(?<entry>[^`]+\/)`/).map { String($0.entry) }
        let written = guidance.matches(of: /(?m)^(?:products|report)=(?<path>\S+)/).map { String($0.path) }

        #expect(written.count == 2)
        for path in written {
            #expect(ignored.contains { path.hasPrefix($0) }, "\(path) is not ignored")
        }
    }

    @Test
    func `the guidance is a file next to the executable, not a link into the checkout`() throws {
        let products = Bundle(for: EndToEndHarness.self).bundleURL.deletingLastPathComponent()
        let bundle = try #require(Bundle(url: products.appendingPathComponent("e2e_e2e.bundle")))
        let guidance = try #require(bundle.resourceURL).appendingPathComponent("Usage.md")

        #expect(try FileManager.default.attributesOfItem(atPath: guidance.path)[.type] as? FileAttributeType == .typeRegular)
    }

    private func tool(_ name: String, _ body: String) throws {
        try e2e.write("#!/bin/sh\n\(body)\n", to: "tools/\(name)")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: e2e.hostRoot.appendingPathComponent("tools/\(name)").path
        )
    }

    private static func code(in guidance: String) -> (spans: [String], blockLines: [Substring]) {
        var spans: [String] = []
        var blockLines: [Substring] = []
        var isInBlock = false
        for line in guidance.split(separator: "\n") {
            if line.hasPrefix("```") {
                isInBlock.toggle()
            } else if isInBlock {
                blockLines.append(line)
            } else {
                spans += line.matches(of: /`([^`]*)`/).map { String($0.1) }
            }
        }
        return (spans, blockLines)
    }

    /// The `e2e` command lines in code spans and code blocks.
    private static func commands(in guidance: String) -> [String] {
        let code = code(in: guidance)
        return code.spans.filter { $0.hasPrefix("e2e ") }
            + code.blockLines.compactMap { line in
                line.firstMatch(of: /^(?:\s*exec )?(?<command>e2e [^#]*)/).map { String($0.command) }
            }
    }

    private static func longAndShortFlags(in text: String) -> Set<String> {
        Set(text.matches(of: /(?:^|[\s\[(|,\/])(?<flag>--?[A-Za-z][A-Za-z0-9-]*)/).map { String($0.flag) })
    }

    private static func helpCommands(for arguments: [String]) -> [[String]] {
        switch arguments.first {
        case "ui":
            let actions = ["start", "observe", "click", "hover", "scroll", "drag", "read", "type", "key"]
            return [["ui", "-h"]] + actions.filter(arguments.contains).map { ["ui", $0, "-h"] }
        case let command? where !command.hasPrefix("-"):
            return [[command, "-h"]]
        default:
            return [["--help"]]
        }
    }

    private static let placeholders = [
        "ID": "0123456789abcdef0123456789abcdef", "IDENTIFIER": "name", "TEXT": "hello", "CHORD": "cmd+n", "PATH": "other.env",
        "WORKER_PATH": "/worker/App.app", "KEY": "E2E_LOCK_WAIT", "VALUE": "600", "SECONDS": "60", "X": "10", "Y": "20", "DX": "0", "DY": "200", "N": "5",
        "X.Y.Z": "0.1.0", "CMD": "true", "SCRIPT": "e2e/setup.sh", "ARGS...": "x",
    ]
}
