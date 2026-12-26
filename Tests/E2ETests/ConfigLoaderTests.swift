import Foundation
import Testing
@testable import e2e

private let requiredKeys = [
    "E2E_SSH_HOST": "vm.local",
    "E2E_SSH_USER": "runner",
    "E2E_HOST_ROOT": "/host",
    "E2E_WORKER_ROOT": "/worker",
    "E2E_WORKER_OUT": "/worker/out",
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

        #expect(config.ssh.hostname == "vm.local")
        #expect(config.ssh.user == "runner")
        #expect(config.hostRoot.path == "/host")
        #expect(config.workerRoot?.path == "/worker")
        #expect(config.workerOut?.path == "/worker/out")
        #expect(config.hostOut.path == "/host/out")
    }

    @Test
    func `applies documented defaults for optional values`() throws {
        let config = try ConfigLoader.load(from: environment())

        #expect(config.ssh.port.number == 22)
        #expect(config.sshOpts == ["-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=accept-new"])
        #expect(config.rsyncOpts == ["-az", "--delete", "--mkpath"])
        #expect(config.rsyncExcludes == [])
        #expect(config.clearWorkerOut == true)
        #expect(config.ssh.connectTimeout.seconds == 5)
        #expect(config.printCommand == false)
        #expect(config.traceFile == nil)
    }

    @Test
    func `defaults the host root to the working directory and host out to its e2e-out`() throws {
        var env = environment()
        env["E2E_HOST_ROOT"] = nil
        env["E2E_HOST_OUT"] = nil

        let config = try ConfigLoader.load(from: env, workingDirectory: "/work")

        #expect(config.hostRoot.path == "/work")
        #expect(config.hostOut.path == "/work/e2e-out")
    }

    @Test
    func `needs no worker root, and then has no worker out`() throws {
        var env = environment()
        env["E2E_WORKER_ROOT"] = nil
        env["E2E_WORKER_OUT"] = nil

        let config = try ConfigLoader.load(from: env)

        #expect(config.workerRoot == nil)
        #expect(config.workerOut == nil)
    }

    @Test
    func `parses typed optional values`() throws {
        let config = try ConfigLoader.load(from: environment([
            "E2E_SSH_PORT": "2222",
            "E2E_CLEAR_WORKER_OUT": "false",
            "E2E_PRINT_COMMAND": "1",
            "E2E_TRACE_FILE": "/tmp/e2e-trace.jsonl",
            "E2E_UNKNOWN": "ignored",
        ]))

        #expect(config.ssh.port.number == 2222)
        #expect(config.clearWorkerOut == false)
        #expect(config.printCommand == true)
        #expect(config.traceFile?.path == "/tmp/e2e-trace.jsonl")
    }

    @Test
    func `an empty value takes the default, except that empty options mean no options`() throws {
        let config = try ConfigLoader.load(from: environment([
            "E2E_SSH_PORT": "",
            "E2E_CLEAR_WORKER_OUT": "",
            "E2E_SSH_OPTS": "",
            "E2E_RSYNC_OPTS": "",
        ]))

        #expect(config.ssh.port.number == 22)
        #expect(config.clearWorkerOut == true)
        #expect(config.sshOpts == [])
        #expect(config.rsyncOpts == [])
    }

    @Test(arguments: [("1", "1"), ("65535", "1")])
    func `accepts the ends of the port and timeout ranges`(port: String, timeout: String) throws {
        let config = try ConfigLoader.load(from: environment(["E2E_SSH_PORT": port, "E2E_CONNECT_TIMEOUT": timeout]))

        #expect(SSHRsync.preflightArgs(config: config).prefix(5) == ["ssh", "-p", port, "-o", "ConnectTimeout=\(timeout)"])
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
        (["E2E_SSH_USER": ""], ConfigLoaderError.missingRequiredKey(.sshUser)),
        (["E2E_CONNECT_TIMEOUT": "not-int"], .invalidInteger(key: .connectTimeout, value: "not-int")),
        (["E2E_PRINT_COMMAND": "truthy"], .invalidBoolean(key: .printCommand, value: "truthy")),
        (["E2E_SSH_PORT": "0"], .outOfRange(key: .sshPort, value: "0", allowed: 1...65535)),
        (["E2E_SSH_PORT": "65536"], .outOfRange(key: .sshPort, value: "65536", allowed: 1...65535)),
        (["E2E_CONNECT_TIMEOUT": "0"], .outOfRange(key: .connectTimeout, value: "0", allowed: 1...Int.max)),
        (["E2E_CONNECT_TIMEOUT": "-5"], .outOfRange(key: .connectTimeout, value: "-5", allowed: 1...Int.max)),
        (["E2E_LOCK_WAIT": "-1"], .outOfRange(key: .lockWait, value: "-1", allowed: 0...Int.max)),
    ])
    func `rejects missing and malformed values by key`(overrides: [String: String], expected: ConfigLoaderError) {
        let error = #expect(throws: ConfigLoaderError.self) {
            _ = try ConfigLoader.load(from: environment(overrides))
        }
        #expect(error == expected)
    }
}

@Suite("Config Loader: Env File and Precedence")
struct ConfigLoaderEnvFileSuite {
    @Test
    func `the environment overrides the env file, which fills missing keys`() throws {
        let config = try ConfigLoader.load(
            from: ["E2E_SSH_HOST": "env-vm.local", "E2E_CONNECT_TIMEOUT": "12"],
            envFile: environment(["E2E_SSH_HOST": "file-vm.local", "E2E_CONNECT_TIMEOUT": "8"])
        )

        #expect(config.ssh.hostname == "env-vm.local")
        #expect(config.ssh.connectTimeout.seconds == 12)
        #expect(config.ssh.user == "runner")
    }

    @Test
    func `load API takes another env file path`() throws {
        try withTemporaryDirectory { tempDir in
            try "E2E_SSH_HOST=default-vm.local\n"
                .write(to: tempDir.appendingPathComponent(".e2e.env"), atomically: true, encoding: .utf8)
            try "E2E_SSH_HOST=custom-vm.local\n"
                .write(to: tempDir.appendingPathComponent("custom.env"), atomically: true, encoding: .utf8)

            var env = environment()
            env["E2E_SSH_HOST"] = nil
            let config = try ConfigLoader.load(from: env, envFilePath: "custom.env", workingDirectory: tempDir.path)
            #expect(config.ssh.hostname == "custom-vm.local")
        }
    }

    @Test
    func `parses quoted env file values and inline comments`() throws {
        try withTemporaryDirectory { tempDir in
            let envFilePath = tempDir.appendingPathComponent(".e2e.env")

            try """
            E2E_SSH_HOST=\"vm.local\" # host
            E2E_SSH_USER='runner user'
            export E2E_HOST_ROOT=/host/path # trailing comment
            E2E_WORKER_ROOT=\"/worker/path\"
            E2E_WORKER_OUT='/worker/path/out # literal hash'
            E2E_HOST_OUT=/host/out
            E2E_PRINT_COMMAND=\"true\"
            E2E_TRACE_FILE=\"/tmp/trace file.jsonl\"
            """.write(to: envFilePath, atomically: true, encoding: .utf8)

            let config = try ConfigLoader.load(from: [:], envFilePath: ".e2e.env", workingDirectory: tempDir.path)
            #expect(config.ssh.hostname == "vm.local")
            #expect(config.ssh.user == "runner user")
            #expect(config.hostRoot.path == "/host/path")
            #expect(config.workerRoot?.path == "/worker/path")
            #expect(config.workerOut?.path == "/worker/path/out # literal hash")
            #expect(config.hostOut.path == "/host/out")
            #expect(config.printCommand == true)
            #expect(config.traceFile?.path == "/tmp/trace file.jsonl")
        }
    }

    @Test
    func `normalizes relative host paths lexically against the working directory`() throws {
        let config = try ConfigLoader.load(
            from: environment([
                "E2E_HOST_ROOT": "./project-root/",
                "E2E_HOST_OUT": "project-root/../e2e-out",
            ]),
            workingDirectory: "/work/dir"
        )

        #expect(config.hostRoot.path == "/work/dir/project-root")
        #expect(config.hostOut.path == "/work/dir/e2e-out")
    }
}

@Suite("Config Loader: History and Host Out")
struct ConfigLoaderHistorySuite {
    @Test(arguments: [
        (["E2E_HISTORY_DIR": "/host/out"], "/host/out", "/host/out"),
        (["E2E_HISTORY_DIR": "/host/out/history"], "/host/out/history", "/host/out"),
        (["E2E_HISTORY_DIR": "/host/kept", "E2E_HOST_OUT": "/host/kept/out"], "/host/kept", "/host/kept/out"),
        (["E2E_HISTORY_DIR": "out/history", "E2E_HOST_OUT": "./out/"], "/work/out/history", "/work/out"),
        (["E2E_HOST_OUT": "/host"], "/host/e2e-history", "/host"),
    ])
    func `refuses a history that lies in host out, or host out in the history`(
        overrides: [String: String],
        history: String,
        hostOut: String
    ) {
        let error = #expect(throws: ConfigLoaderError.self) {
            _ = try ConfigLoader.load(from: environment(overrides), workingDirectory: "/work")
        }
        #expect(error == .historyOverlapsHostOut(
            history: HostPath(history, relativeTo: "/"),
            hostOut: HostPath(hostOut, relativeTo: "/")
        ))
    }

    @Test(arguments: [
        (["E2E_HISTORY_DIR": "/host/out2"], "/host/out2"),
        (["E2E_HISTORY_DIR": "/host/ou"], "/host/ou"),
        ([:], "/host/e2e-history"),
    ])
    func `accepts a history beside host out`(overrides: [String: String], history: String) throws {
        let config = try ConfigLoader.load(from: environment(overrides), workingDirectory: "/work")

        #expect(config.historyDir.path == history)
    }
}

@Suite("Config Loader: Rsync Excludes")
struct ConfigLoaderRsyncExcludeFileSuite {
    @Test(arguments: [
        (".git,.build", [".git", ".build"]),
        (" .git , .build,, DerivedData ,", [".git", ".build", "DerivedData"]),
    ])
    func `splits E2E_RSYNC_EXCLUDES into trimmed patterns`(list: String, patterns: [String]) throws {
        let config = try ConfigLoader.load(from: environment(["E2E_RSYNC_EXCLUDES": list]))

        #expect(config.rsyncExcludes == patterns)
    }

    @Test(arguments: [
        ([:], false, nil),
        (["E2E_RSYNC_EXCLUDE_FILE": " "], false, nil),
        ([:], true, "/work/e2e/excludes.rsync"),
        (["E2E_RSYNC_EXCLUDE_FILE": " /tmp/custom.rsync\n"], true, "/tmp/custom.rsync"),
        (["E2E_RSYNC_EXCLUDE_FILE": "rsync/../custom.rsync"], false, "/work/custom.rsync"),
    ] as [([String: String], Bool, String?)])
    func `uses the configured exclude file, else e2e/excludes.rsync when it exists`(
        overrides: [String: String],
        defaultFileExists: Bool,
        expected: String?
    ) throws {
        try withTemporaryDirectory { tempDir in
            if defaultFileExists {
                let e2eDir = tempDir.appendingPathComponent("e2e")
                try FileManager.default.createDirectory(at: e2eDir, withIntermediateDirectories: true)
                try "".write(to: e2eDir.appendingPathComponent("excludes.rsync"), atomically: true, encoding: .utf8)
            }

            let config = try ConfigLoader.load(from: environment(overrides), workingDirectory: tempDir.path)
            #expect(config.rsyncExcludeFile?.path == expected?.replacingOccurrences(of: "/work", with: tempDir.path))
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
