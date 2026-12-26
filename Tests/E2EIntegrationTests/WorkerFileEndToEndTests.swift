import Foundation
import Testing

@Suite("Worker file End-to-End")
struct WorkerFileEndToEndTests {
    private let e2e: EndToEndHarness
    private static let login = "E2E_SSH_HOST=vm.local\nE2E_SSH_USER=runner\n"

    init() throws {
        e2e = try EndToEndHarness(includeDefaultWorkerLogin: false)
    }

    private var workerFile: URL { e2e.home.appendingPathComponent(".config/e2e/worker.env") }

    private func writeWorkerFile(_ content: String) throws {
        try e2e.write(content, to: "~/.config/e2e/worker.env")
    }

    @Test(arguments: [
        ["exec", "--", "make"],
        ["ui", "status"],
        ["lock", "status"],
        ["doctor"],
    ])
    func `the worker file's ssh keys alone reach the worker`(arguments: [String]) async throws {
        try writeWorkerFile(Self.login + "E2E_SSH_PORT=2222\n")

        let result = try await e2e.run(arguments)

        #expect(result.exitCode == 0)
        let remoteShells = result.fakeCalls.compactMap(\.remoteShell)
        #expect(!remoteShells.isEmpty)
        #expect(remoteShells.allSatisfy { $0.contains("-p 2222") })
    }

    @Test(arguments: [
        ("", [String: String](), "2001"),
        ("E2E_SSH_PORT=2002\n", [:], "2002"),
        ("E2E_SSH_PORT=2002\n", ["E2E_SSH_PORT": "2003"], "2003"),
        ("", ["E2E_SSH_PORT": "2003"], "2003"),
    ])
    func `the env file wins over the worker file, and the environment over both`(
        localFile: String,
        environment: [String: String],
        port: String
    ) async throws {
        try writeWorkerFile(Self.login + "E2E_SSH_PORT=2001\n")
        try e2e.write(localFile, to: "e2e/local.env")

        let result = try await e2e.run(["config", "E2E_SSH_PORT"], environment: environment)

        #expect(result.exitCode == 0)
        #expect(result.stdout.hasPrefix("\(port) (from "))
    }

    @Test
    func `config names the worker file as the source of each value it supplies`() async throws {
        try writeWorkerFile(Self.login + "E2E_SSH_PORT=2222\nE2E_SSH_OPTS=\n")
        try e2e.write("E2E_SSH_USER=builder\n", to: "e2e/local.env")

        let result = try await e2e.run(["config"])

        #expect(result.exitCode == 0)
        #expect(result.stdout.hasPrefix("""
            E2E_SSH_HOST=vm.local (from \(workerFile.path))
            E2E_SSH_USER=builder (from e2e/local.env)
            E2E_SSH_PORT=2222 (from \(workerFile.path))
            E2E_SSH_OPTS= (from \(workerFile.path))

            """))
    }

    @Test
    func `the worker file is read below a file named with --env-file`() async throws {
        try writeWorkerFile(Self.login)
        try "E2E_SSH_USER=builder\n".write(to: e2e.hostRoot.appendingPathComponent("other.env"), atomically: true, encoding: .utf8)

        let result = try await e2e.run(["config", "-e", "other.env", "E2E_SSH_HOST"])

        #expect(result.stdout == "vm.local (from \(workerFile.path))\n")
    }

    @Test(arguments: [
        ["exec", "--", "make"],
        ["config"],
    ])
    func `a retired key in the worker file is refused with that file`(arguments: [String]) async throws {
        try writeWorkerFile(Self.login + "E2E_TIMEOUT_SSH=9\n")

        let result = try await e2e.run(arguments)

        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: config: E2E_TIMEOUT_SSH was renamed to E2E_CONNECT_TIMEOUT in 0.8; rename it in \(workerFile.path)\n")
        #expect(result.phases == [])
    }

    @Test(arguments: ["E2E_SSH_HOST", "E2E_SSH_USER"])
    func `a missing ssh key names the worker file as the place to set it`(key: String) async throws {
        let other = key == "E2E_SSH_HOST" ? "E2E_SSH_USER" : "E2E_SSH_HOST"

        let result = try await e2e.run(["exec", "--", "make"], environment: [other: "x"])

        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: config: set \(key) in \(workerFile.path), the environment or --env-file\n")
    }

    @Test(arguments: [
        ("E2E_SSH_HOST=\n", [:], "e2e/local.env"),
        ("E2E_SSH_HOST=file.local\n", ["E2E_SSH_HOST": ""], "the environment"),
    ])
    func `an empty value that hides a set ssh key is named instead of the worker file`(
        localFile: String, environment: [String: String], source: String
    ) async throws {
        try writeWorkerFile(Self.login)
        try e2e.write(localFile, to: "e2e/local.env")
        let hidden = environment.isEmpty ? workerFile.path : "e2e/local.env"
        let remedy = "set E2E_SSH_HOST in \(source), where it is empty and hides the value in \(hidden), or remove it there"

        let exec = try await e2e.run(["exec", "--", "make"], environment: environment)
        let doctor = try await e2e.run(["doctor"], environment: environment)

        #expect(exec.exitCode == 1)
        #expect(exec.stderr == "error: config: \(remedy)\n")
        #expect(doctor.exitCode == 1)
        #expect(doctor.stderr == "[ ] config loaded\n    hint: \(remedy) and rerun `e2e doctor`\n")
    }

    @Test
    func `an empty value that hides a set worker root is named instead of the project file`() async throws {
        try writeWorkerFile(Self.login)
        try e2e.write(EndToEndHarness.currentUsages + "E2E_WORKER_ROOT=/w\n", to: "e2e/project.env")
        try e2e.write("E2E_WORKER_ROOT=\n", to: "e2e/local.env")

        let result = try await e2e.run(["exec", "--", "make"], unset: ["E2E_WORKER_ROOT"])

        let project = try e2e.workingDirectory()
        #expect(result.exitCode == 1)
        #expect(result.stderr == "error: config: set E2E_WORKER_ROOT in \(project)/e2e/local.env, "
            + "where it is empty and hides the value in \(project)/e2e/project.env, or remove it there\n")
    }

    @Test
    func `doctor names the worker file for a missing ssh key`() async throws {
        let result = try await e2e.run(["doctor"])

        #expect(result.exitCode == 1)
        #expect(result.stderr == """
            [ ] config loaded
                hint: set E2E_SSH_HOST in \(workerFile.path), the environment or --env-file and rerun `e2e doctor`

            """)
    }

    @Test(arguments: [["E2E_SSH_HOST", "new.local"], []])
    func `config set reports a worker file it cannot decode and leaves it as it is`(keyAndValue: [String]) async throws {
        try writeWorkerFile(Self.login)
        let content = Data("# caf\u{e9}\n".unicodeScalars.map { UInt8($0.value) }) + Data(Self.login.utf8)
        try content.write(to: workerFile)

        let result = try await e2e.run(["config", "set", "-e", workerFile.path] + keyAndValue)

        #expect(result.exitCode == 1)
        #expect(result.stderr.hasPrefix("error: could not read \(workerFile.path): "))
        #expect(try Data(contentsOf: workerFile) == content)
    }

    @Test
    func `config set reports a worker file it may not read and leaves it as it is`() async throws {
        try writeWorkerFile(Self.login)
        try FileManager.default.setAttributes([.posixPermissions: 0o200], ofItemAtPath: workerFile.path)

        let result = try await e2e.run(["config", "set", "-e", workerFile.path, "E2E_SSH_HOST", "new.local"])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: workerFile.path)

        #expect(result.exitCode == 1)
        #expect(result.stderr.hasPrefix("error: could not read \(workerFile.path): "))
        #expect(try String(contentsOf: workerFile, encoding: .utf8) == Self.login)
    }

    @Test
    func `config set creates the worker file and its folder, then updates it`() async throws {
        let created = try await e2e.run(["config", "set", "--env-file", workerFile.path, "E2E_SSH_HOST", "old.local"])
        let updated = try await e2e.run(["config", "set", "--env-file", workerFile.path, "E2E_SSH_HOST", "vm.local"])

        #expect(created.exitCode == 0)
        #expect(updated.exitCode == 0)
        #expect(try String(contentsOf: workerFile, encoding: .utf8) == "E2E_SSH_HOST=vm.local\n")
    }

    @Test(arguments: [Self.login, nil])
    func `config set writes the file that a symlinked worker file leads to, also when it is missing`(content: String?) async throws {
        try e2e.write("", to: "~/dotfiles/README")
        if let content { try e2e.write(content, to: "~/dotfiles/worker.env") }
        let folder = workerFile.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: workerFile.path, withDestinationPath: "../../dotfiles/worker.env")

        let result = try await e2e.run(["config", "set", "-e", workerFile.path, "E2E_SSH_HOST", "new.local"])

        #expect(result.exitCode == 0)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: workerFile.path) == "../../dotfiles/worker.env")
        let written = try String(contentsOf: e2e.home.appendingPathComponent("dotfiles/worker.env"), encoding: .utf8)
        #expect(written == (content == nil ? "E2E_SSH_HOST=new.local\n" : "E2E_SSH_HOST=new.local\nE2E_SSH_USER=runner\n"))
    }

    @Test
    func `config set creates the missing folder that a symlinked worker file leads into`() async throws {
        try FileManager.default.createDirectory(at: workerFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: workerFile.path, withDestinationPath: "../dotfiles/worker.env")

        let result = try await e2e.run(["config", "set", "-e", workerFile.path, "E2E_SSH_USER", "runner"])

        #expect(result.exitCode == 0)
        #expect(try String(contentsOf: e2e.home.appendingPathComponent(".config/dotfiles/worker.env"), encoding: .utf8) == "E2E_SSH_USER=runner\n")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: workerFile.path) == "../dotfiles/worker.env")
    }

    @Test
    func `config set reports a worker file that is a symlink to itself`() async throws {
        try FileManager.default.createDirectory(at: workerFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: workerFile.path, withDestinationPath: "worker.env")

        let result = try await e2e.run(["config", "set", "-e", workerFile.path, "E2E_SSH_USER", "runner"])

        #expect(result.exitCode == 1)
        #expect(result.stderr.hasPrefix("error: could not "))
    }

    @Test(arguments: [["exec", "--", "make"], ["ui", "status"], ["doctor"], ["config"]])
    func `an env file named on the command line has to exist`(arguments: [String]) async throws {
        try writeWorkerFile(Self.login)

        let result = try await e2e.run([arguments[0], "-e", "tpyo.env"] + arguments.dropFirst())

        #expect(result.exitCode == 1)
        #expect((result.stdout + result.stderr).contains("check tpyo.env, which cannot be read (No such file or directory)"))
        #expect(result.fakeCalls == [])
    }

    @Test(arguments: ["~/.config/e2e/worker.env", "e2e/project.env", "e2e/local.env"])
    func `a config file that is not UTF-8 is an error that names it`(file: String) async throws {
        try writeWorkerFile(Self.login)
        try e2e.write("", to: file)
        let path = file.hasPrefix("~/") ? e2e.home.appendingPathComponent(String(file.dropFirst(2))) : e2e.hostRoot.appendingPathComponent(file)
        try Data([0x45, 0x3D, 0xFC, 0x0A]).write(to: path)

        let result = try await e2e.run(["exec", "--", "make"])

        #expect(result.exitCode == 1)
        #expect(result.stderr.contains("error: config: check "))
        #expect(result.stderr.contains("\(file.replacingOccurrences(of: "~/", with: "")), which cannot be read (not UTF-8 text)\n"))
        #expect(result.fakeCalls == [])
    }

    @Test
    func `a regular file named e2e leaves the project without config files`() async throws {
        try writeWorkerFile(Self.login)
        try e2e.write("#!/bin/sh\n", to: "e2e")

        let result = try await e2e.run(["exec", "--", "make"])

        #expect(result.exitCode == 0)
    }

    @Test
    func `the env file may be an empty device or a pipe`() async throws {
        try writeWorkerFile(Self.login)
        let pipe = e2e.home.appendingPathComponent("pipe").path
        #expect(mkfifo(pipe, 0o600) == 0)
        let writer = Process()
        writer.executableURL = URL(fileURLWithPath: "/bin/sh")
        writer.arguments = ["-c", "echo E2E_SSH_PORT=2222 > \"$0\"", pipe]
        try writer.run()
        defer { writer.terminate() }

        let fromPipe = try await e2e.run(["config", "-e", pipe, "E2E_SSH_PORT"])
        let empty = try await e2e.run(["config", "-e", "/dev/null", "E2E_SSH_PORT"])

        #expect(fromPipe.stdout.hasPrefix("2222 (from "))
        #expect(empty.stdout == "22 (default)\n")
        #expect(empty.exitCode == 0)
    }

    @Test
    func `config set follows a relative symlink from the real folder it lies in`() async throws {
        try e2e.write("", to: "~/dotfiles/e2e/other")
        try FileManager.default.createDirectory(at: e2e.home.appendingPathComponent(".config"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: e2e.home.appendingPathComponent(".config/e2e").path, withDestinationPath: "../dotfiles/e2e")
        try FileManager.default.createSymbolicLink(
            atPath: e2e.home.appendingPathComponent("dotfiles/e2e/worker.env").path, withDestinationPath: "../private/worker.env"
        )

        let result = try await e2e.run(["config", "set", "-e", workerFile.path, "E2E_SSH_USER", "runner"])

        #expect(result.exitCode == 0)
        #expect(try String(contentsOf: e2e.home.appendingPathComponent("dotfiles/private/worker.env"), encoding: .utf8) == "E2E_SSH_USER=runner\n")
        #expect(!FileManager.default.fileExists(atPath: e2e.home.appendingPathComponent(".config/private").path))
    }
}
