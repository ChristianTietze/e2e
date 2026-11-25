import Foundation
import Testing
@testable import e2e

private let currentDirectoryLock = NSLock()

@Suite("Config Loader: Required and Defaults")
struct ConfigLoaderRequiredAndDefaultsSuite {
    @Test
    func `loads required keys from env`() throws {
        let config = try ConfigLoader.load(from: [
            "E2E_SSH_HOST": "vm.local",
            "E2E_SSH_USER": "runner",
            "E2E_HOST_ROOT": "/host",
            "E2E_GUEST_ROOT": "/guest",
            "E2E_GUEST_OUT": "/guest/out",
            "E2E_HOST_OUT": "/host/out"
        ])

        #expect(config.sshHost == "vm.local")
        #expect(config.sshUser == "runner")
        #expect(config.hostRoot == "/host")
        #expect(config.guestRoot == "/guest")
        #expect(config.guestOut == "/guest/out")
        #expect(config.hostOut == "/host/out")
    }

    @Test
    func `applies documented defaults for optional values`() throws {
        let config = try ConfigLoader.load(from: [
            "E2E_SSH_HOST": "vm.local",
            "E2E_SSH_USER": "runner",
            "E2E_HOST_ROOT": "/host",
            "E2E_GUEST_ROOT": "/guest",
            "E2E_GUEST_OUT": "/guest/out",
            "E2E_HOST_OUT": "/host/out"
        ])

        #expect(config.sshPort == 22)
        #expect(config.sshOpts == "-o BatchMode=yes -o StrictHostKeyChecking=accept-new")
        #expect(config.rsyncOpts == "-az --delete --mkpath")
        #expect(config.rsyncExcludes == "")
        #expect(config.rsyncExcludeFile == "")
        #expect(config.clearGuestOut == true)
        #expect(config.timeoutSSH == 5)
        #expect(config.printCommand == false)
        #expect(config.traceFile == "")
    }
}

@Suite("Config Loader: Dotenv and Precedence")
struct ConfigLoaderDotenvSuite {
    @Test
    func `env overrides dotenv values`() throws {
        let config = try ConfigLoader.load(
            from: [
                "E2E_SSH_HOST": "env-vm.local",
                "E2E_SSH_USER": "env-runner",
                "E2E_HOST_ROOT": "/env-host",
                "E2E_GUEST_ROOT": "/env-guest",
                "E2E_GUEST_OUT": "/env-guest/out",
                "E2E_HOST_OUT": "/env-host/out",
                "E2E_TIMEOUT_SSH": "12"
            ],
            dotenv: [
                "E2E_SSH_HOST": "file-vm.local",
                "E2E_SSH_USER": "file-runner",
                "E2E_HOST_ROOT": "/file-host",
                "E2E_GUEST_ROOT": "/file-guest",
                "E2E_GUEST_OUT": "/file-guest/out",
                "E2E_HOST_OUT": "/file-host/out",
                "E2E_TIMEOUT_SSH": "8"
            ]
        )

        #expect(config.sshHost == "env-vm.local")
        #expect(config.timeoutSSH == 12)
    }

    @Test
    func `uses dotenv for missing env keys`() throws {
        let config = try ConfigLoader.load(
            from: [
                "E2E_SSH_HOST": "env-vm.local",
                "E2E_SSH_USER": "env-runner"
            ],
            dotenv: [
                "E2E_HOST_ROOT": "/file-host",
                "E2E_GUEST_ROOT": "/file-guest",
                "E2E_GUEST_OUT": "/file-guest/out",
                "E2E_HOST_OUT": "/file-host/out"
            ]
        )

        #expect(config.hostRoot == "/file-host")
        #expect(config.guestRoot == "/file-guest")
        #expect(config.guestOut == "/file-guest/out")
        #expect(config.hostOut == "/file-host/out")
    }

    @Test
    func `ignores unknown keys`() throws {
        let config = try ConfigLoader.load(from: [
            "E2E_SSH_HOST": "vm.local",
            "E2E_SSH_USER": "runner",
            "E2E_HOST_ROOT": "/host",
            "E2E_GUEST_ROOT": "/guest",
            "E2E_GUEST_OUT": "/guest/out",
            "E2E_HOST_OUT": "/host/out",
            "E2E_UNKNOWN": "ignored"
        ])

        #expect(config.sshHost == "vm.local")
    }

    @Test
    func `loads trace file path when configured`() throws {
        let config = try ConfigLoader.load(from: [
            "E2E_SSH_HOST": "vm.local",
            "E2E_SSH_USER": "runner",
            "E2E_HOST_ROOT": "/host",
            "E2E_GUEST_ROOT": "/guest",
            "E2E_GUEST_OUT": "/guest/out",
            "E2E_HOST_OUT": "/host/out",
            "E2E_TRACE_FILE": "/tmp/e2e-trace.jsonl"
        ])

        #expect(config.traceFile == "/tmp/e2e-trace.jsonl")
    }

    @Test
    func `throws for missing required keys`() {
        #expect(throws: ConfigLoaderError.self) {
            _ = try ConfigLoader.load(from: [
                "E2E_SSH_HOST": "vm.local"
            ])
        }
    }

    @Test
    func `throws for malformed integer values`() {
        #expect(throws: ConfigLoaderError.self) {
            _ = try ConfigLoader.load(from: [
                "E2E_SSH_HOST": "vm.local",
                "E2E_SSH_USER": "runner",
                "E2E_HOST_ROOT": "/host",
                "E2E_GUEST_ROOT": "/guest",
                "E2E_GUEST_OUT": "/guest/out",
                "E2E_HOST_OUT": "/host/out",
                "E2E_TIMEOUT_SSH": "not-int"
            ])
        }
    }

    @Test
    func `throws for malformed boolean values`() {
        #expect(throws: ConfigLoaderError.self) {
            _ = try ConfigLoader.load(from: [
                "E2E_SSH_HOST": "vm.local",
                "E2E_SSH_USER": "runner",
                "E2E_HOST_ROOT": "/host",
                "E2E_GUEST_ROOT": "/guest",
                "E2E_GUEST_OUT": "/guest/out",
                "E2E_HOST_OUT": "/host/out",
                "E2E_PRINT_COMMAND": "truthy"
            ])
        }
    }

    @Test
    func `load API allows overriding dotenv path`() throws {
        try withTemporaryDirectory { tempDir in
            let defaultDotenvPath = tempDir.appendingPathComponent(".e2e.env")
            let customDotenvPath = tempDir.appendingPathComponent("custom.env")

            try """
            E2E_SSH_HOST=default-vm.local
            E2E_SSH_USER=default-runner
            E2E_HOST_ROOT=/default-host
            E2E_GUEST_ROOT=/default-guest
            E2E_GUEST_OUT=/default-guest/out
            E2E_HOST_OUT=/default-host/out
            """.write(to: defaultDotenvPath, atomically: true, encoding: .utf8)

            try """
            E2E_SSH_HOST=custom-vm.local
            E2E_SSH_USER=custom-runner
            E2E_HOST_ROOT=/custom-host
            E2E_GUEST_ROOT=/custom-guest
            E2E_GUEST_OUT=/custom-guest/out
            E2E_HOST_OUT=/custom-host/out
            """.write(to: customDotenvPath, atomically: true, encoding: .utf8)

            try withCurrentDirectory(tempDir) {
                let config = try ConfigLoader.load(from: [:], dotenvPath: "custom.env")
                #expect(config.sshHost == "custom-vm.local")
                #expect(config.sshUser == "custom-runner")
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
            E2E_HOST_ROOT=/host/path # trailing comment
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
    func `normalizes relative host paths against current working directory`() throws {
        try withTemporaryDirectory { tempDir in
            let hostRoot = tempDir.appendingPathComponent("project-root")
            try FileManager.default.createDirectory(at: hostRoot, withIntermediateDirectories: true)

            try withCurrentDirectory(tempDir) {
                let config = try ConfigLoader.load(from: [
                    "E2E_SSH_HOST": "vm.local",
                    "E2E_SSH_USER": "runner",
                    "E2E_HOST_ROOT": "project-root",
                    "E2E_GUEST_ROOT": "/guest",
                    "E2E_GUEST_OUT": "/guest/out",
                    "E2E_HOST_OUT": "e2e-out"
                ])

                let expectedHostRoot = URL(fileURLWithPath: hostRoot.path).resolvingSymlinksInPath().path
                let actualHostRoot = URL(fileURLWithPath: config.hostRoot).resolvingSymlinksInPath().path
                let actualHostOut = config.hostOut

                #expect(actualHostRoot == expectedHostRoot)
                #expect(actualHostOut.hasPrefix("/"))
                #expect(actualHostOut.hasSuffix("/e2e-out"))
            }
        }
    }

    @Test
    func `normalizes existing and missing host paths to the same parent`() throws {
        try withTemporaryDirectory { tempDir in
            try FileManager.default.createDirectory(
                at: tempDir.appendingPathComponent("project-root"),
                withIntermediateDirectories: true
            )

            try withCurrentDirectory(tempDir) {
                let cwd = FileManager.default.currentDirectoryPath
                let config = try ConfigLoader.load(from: [
                    "E2E_SSH_HOST": "vm.local",
                    "E2E_SSH_USER": "runner",
                    "E2E_HOST_ROOT": "./project-root/",
                    "E2E_GUEST_ROOT": "/guest",
                    "E2E_GUEST_OUT": "/guest/out",
                    "E2E_HOST_OUT": "project-root/../e2e-out"
                ])

                #expect(config.hostRoot == cwd + "/project-root")
                #expect(config.hostOut == cwd + "/e2e-out")
            }
        }
    }
}

@Suite("Config Loader: Rsync Exclude File")
struct ConfigLoaderRsyncExcludeFileSuite {
    @Test
    func `maps E2E_RSYNC_EXCLUDES to inline excludes`() throws {
        let config = try ConfigLoader.load(from: [
            "E2E_SSH_HOST": "vm.local",
            "E2E_SSH_USER": "runner",
            "E2E_HOST_ROOT": "/host",
            "E2E_GUEST_ROOT": "/guest",
            "E2E_GUEST_OUT": "/guest/out",
            "E2E_HOST_OUT": "/host/out",
            "E2E_RSYNC_EXCLUDES": ".git,.build"
        ])

        #expect(config.rsyncExcludes == ".git,.build")
        #expect(config.rsyncExcludeFile == "")
    }

    @Test
    func `uses E2E_RSYNC_EXCLUDE_FILE from env when provided`() throws {
        let config = try ConfigLoader.load(from: [
            "E2E_SSH_HOST": "vm.local",
            "E2E_SSH_USER": "runner",
            "E2E_HOST_ROOT": "/host",
            "E2E_GUEST_ROOT": "/guest",
            "E2E_GUEST_OUT": "/guest/out",
            "E2E_HOST_OUT": "/host/out",
            "E2E_RSYNC_EXCLUDE_FILE": "/tmp/custom.rsync"
        ])

        #expect(config.rsyncExcludes == "")
        #expect(config.rsyncExcludeFile == "/tmp/custom.rsync")
    }

    @Test
    func `uses default e2e excludes file when present`() throws {
        try withTemporaryDirectory { tempDir in
            let e2eDir = tempDir.appendingPathComponent("e2e")
            try FileManager.default.createDirectory(at: e2eDir, withIntermediateDirectories: true)
            let excludeFile = e2eDir.appendingPathComponent("excludes.rsync")
            try "".write(to: excludeFile, atomically: true, encoding: .utf8)

            try withCurrentDirectory(tempDir) {
                let config = try ConfigLoader.load(from: [
                    "E2E_SSH_HOST": "vm.local",
                    "E2E_SSH_USER": "runner",
                    "E2E_HOST_ROOT": "/host",
                    "E2E_GUEST_ROOT": "/guest",
                    "E2E_GUEST_OUT": "/guest/out",
                    "E2E_HOST_OUT": "/host/out"
                ])

                #expect(config.rsyncExcludes == "")
                #expect(config.rsyncExcludeFile == "e2e/excludes.rsync")
            }
        }
    }

    @Test
    func `uses empty rsync excludes when env is missing and default file does not exist`() throws {
        try withTemporaryDirectory { tempDir in
            try withCurrentDirectory(tempDir) {
                let config = try ConfigLoader.load(from: [
                    "E2E_SSH_HOST": "vm.local",
                    "E2E_SSH_USER": "runner",
                    "E2E_HOST_ROOT": "/host",
                    "E2E_GUEST_ROOT": "/guest",
                    "E2E_GUEST_OUT": "/guest/out",
                    "E2E_HOST_OUT": "/host/out"
                ])

                #expect(config.rsyncExcludes == "")
                #expect(config.rsyncExcludeFile == "")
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
