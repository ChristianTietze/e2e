import Foundation
import Testing
@testable import e2e

private let currentDirectoryLock = NSLock()

private let requiredKeys = [
    "E2E_SSH_HOST": "vm.local",
    "E2E_SSH_USER": "runner",
    "E2E_HOST_ROOT": "/host",
    "E2E_GUEST_ROOT": "/guest",
    "E2E_GUEST_OUT": "/guest/out",
    "E2E_HOST_OUT": "/host/out",
]

/// `requiredKeys` with `overrides` applied.
private func environment(_ overrides: [String: String] = [:]) -> [String: String] {
    requiredKeys.merging(overrides) { _, override in override }
}

@Suite("Config Loader: Required and Defaults")
struct ConfigLoaderRequiredAndDefaultsSuite {
    @Test
    func `loads required keys from env`() throws {
        let config = try ConfigLoader.load(from: environment())

        #expect(config.sshHost == "vm.local")
        #expect(config.sshUser == "runner")
        #expect(config.hostRoot == "/host")
        #expect(config.guestRoot == "/guest")
        #expect(config.guestOut == "/guest/out")
        #expect(config.hostOut == "/host/out")
    }

    @Test
    func `applies documented defaults for optional values`() throws {
        let config = try ConfigLoader.load(from: environment())

        #expect(config.sshPort == 22)
        #expect(config.sshOpts == ["-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=accept-new"])
        #expect(config.rsyncOpts == ["-az", "--delete", "--mkpath"])
        #expect(config.rsyncExcludes == "")
        #expect(config.clearGuestOut == true)
        #expect(config.timeoutSSH == 5)
        #expect(config.printCommand == false)
        #expect(config.traceFile == "")
    }

    @Test
    func `parses typed optional values`() throws {
        let config = try ConfigLoader.load(from: environment([
            "E2E_SSH_PORT": "2222",
            "E2E_CLEAR_GUEST_OUT": "false",
            "E2E_PRINT_COMMAND": "1",
            "E2E_TRACE_FILE": "/tmp/e2e-trace.jsonl",
            "E2E_UNKNOWN": "ignored",
        ]))

        #expect(config.sshPort == 2222)
        #expect(config.clearGuestOut == false)
        #expect(config.printCommand == true)
        #expect(config.traceFile == "/tmp/e2e-trace.jsonl")
    }

    @Test(arguments: [
        ("-o 'ProxyCommand=ssh -W %h:%p jump'", ["-o", "ProxyCommand=ssh -W %h:%p jump"]),
        (#"-o "User=it's""#, ["-o", "User=it's"]),
        (#"-o IdentityFile=/keys/my\ vm"#, ["-o", "IdentityFile=/keys/my vm"]),
        ("  -4\t-o ''  ", ["-4", "-o"]),
    ])
    func `splits option values into words as a shell would`(raw: String, expected: [String]) throws {
        let config = try ConfigLoader.load(from: environment(["E2E_SSH_OPTS": raw, "E2E_RSYNC_OPTS": raw]))
        #expect(config.sshOpts.words == expected)
        #expect(config.rsyncOpts.words == expected)
    }

    @Test(arguments: [
        (["E2E_SSH_USER": ""], ConfigLoaderError.missingRequiredKey("E2E_SSH_USER")),
        (["E2E_TIMEOUT_SSH": "not-int"], .invalidInteger(key: "E2E_TIMEOUT_SSH", value: "not-int")),
        (["E2E_PRINT_COMMAND": "truthy"], .invalidBoolean(key: "E2E_PRINT_COMMAND", value: "truthy")),
    ])
    func `rejects missing and malformed values by key`(overrides: [String: String], expected: ConfigLoaderError) {
        let error = #expect(throws: ConfigLoaderError.self) {
            _ = try ConfigLoader.load(from: environment(overrides))
        }
        #expect(error == expected)
    }
}

@Suite("Config Loader: Dotenv and Precedence")
struct ConfigLoaderDotenvSuite {
    @Test
    func `env overrides dotenv values and dotenv fills missing keys`() throws {
        let config = try ConfigLoader.load(
            from: ["E2E_SSH_HOST": "env-vm.local", "E2E_TIMEOUT_SSH": "12"],
            dotenv: environment(["E2E_SSH_HOST": "file-vm.local", "E2E_TIMEOUT_SSH": "8"])
        )

        #expect(config.sshHost == "env-vm.local")
        #expect(config.timeoutSSH == 12)
        #expect(config.sshUser == "runner")
    }

    @Test
    func `load API allows overriding dotenv path`() throws {
        try withTemporaryDirectory { tempDir in
            try "E2E_SSH_HOST=default-vm.local\n"
                .write(to: tempDir.appendingPathComponent(".e2e.env"), atomically: true, encoding: .utf8)
            try "E2E_SSH_HOST=custom-vm.local\n"
                .write(to: tempDir.appendingPathComponent("custom.env"), atomically: true, encoding: .utf8)

            try withCurrentDirectory(tempDir) {
                var env = environment()
                env["E2E_SSH_HOST"] = nil
                let config = try ConfigLoader.load(from: env, dotenvPath: "custom.env")
                #expect(config.sshHost == "custom-vm.local")
            }
        }
    }

    @Test
    func `parses quoted dotenv values and inline comments`() throws {
        try withTemporaryDirectory { tempDir in
            let dotenvPath = tempDir.appendingPathComponent(".e2e.env")

            try """
            E2E_SSH_HOST=\"vm.local\" # host
            E2E_SSH_USER='runner user'
            export E2E_HOST_ROOT=/host/path # trailing comment
            E2E_GUEST_ROOT=\"/guest/path\"
            E2E_GUEST_OUT='/guest/path/out # literal hash'
            E2E_HOST_OUT=/host/out
            E2E_PRINT_COMMAND=\"true\"
            E2E_TRACE_FILE=\"/tmp/trace file.jsonl\"
            """.write(to: dotenvPath, atomically: true, encoding: .utf8)

            try withCurrentDirectory(tempDir) {
                let config = try ConfigLoader.load(from: [:], dotenvPath: ".e2e.env")
                #expect(config.sshHost == "vm.local")
                #expect(config.sshUser == "runner user")
                #expect(config.hostRoot == "/host/path")
                #expect(config.guestRoot == "/guest/path")
                #expect(config.guestOut == "/guest/path/out # literal hash")
                #expect(config.hostOut == "/host/out")
                #expect(config.printCommand == true)
                #expect(config.traceFile == "/tmp/trace file.jsonl")
            }
        }
    }

    @Test
    func `normalizes relative host paths lexically against the working directory`() throws {
        try withTemporaryDirectory { tempDir in
            try FileManager.default.createDirectory(
                at: tempDir.appendingPathComponent("project-root"),
                withIntermediateDirectories: true
            )

            try withCurrentDirectory(tempDir) {
                let cwd = FileManager.default.currentDirectoryPath
                let config = try ConfigLoader.load(from: environment([
                    "E2E_HOST_ROOT": "./project-root/",
                    "E2E_HOST_OUT": "project-root/../e2e-out",
                ]))

                #expect(config.hostRoot == cwd + "/project-root")
                #expect(config.hostOut == cwd + "/e2e-out")
            }
        }
    }
}

@Suite("Config Loader: Rsync Excludes")
struct ConfigLoaderRsyncExcludeFileSuite {
    @Test
    func `maps E2E_RSYNC_EXCLUDES to inline excludes`() throws {
        let config = try ConfigLoader.load(from: environment(["E2E_RSYNC_EXCLUDES": ".git,.build"]))

        #expect(config.rsyncExcludes == ".git,.build")
    }

    @Test(arguments: [
        ([:], false, ""),
        ([:], true, "e2e/excludes.rsync"),
        (["E2E_RSYNC_EXCLUDE_FILE": "/tmp/custom.rsync"], true, "/tmp/custom.rsync"),
    ] as [([String: String], Bool, String)])
    func `uses the configured exclude file, else e2e/excludes.rsync when it exists`(
        overrides: [String: String],
        defaultFileExists: Bool,
        expected: String
    ) throws {
        try withTemporaryDirectory { tempDir in
            if defaultFileExists {
                let e2eDir = tempDir.appendingPathComponent("e2e")
                try FileManager.default.createDirectory(at: e2eDir, withIntermediateDirectories: true)
                try "".write(to: e2eDir.appendingPathComponent("excludes.rsync"), atomically: true, encoding: .utf8)
            }

            try withCurrentDirectory(tempDir) {
                let config = try ConfigLoader.load(from: environment(overrides))
                #expect(config.rsyncExcludeFile == expected)
            }
        }
    }
}

private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
    let temporaryDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("e2e-config-loader-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
    try body(temporaryDirectory)
}

private func withCurrentDirectory(_ directory: URL, _ body: () throws -> Void) throws {
    currentDirectoryLock.lock()
    defer { currentDirectoryLock.unlock() }

    let previousDirectory = FileManager.default.currentDirectoryPath
    guard FileManager.default.changeCurrentDirectoryPath(directory.path) else {
        throw TestError.failedToChangeDirectory(directory.path)
    }
    defer { _ = FileManager.default.changeCurrentDirectoryPath(previousDirectory) }
    try body()
}

private enum TestError: Error {
    case failedToChangeDirectory(String)
}
