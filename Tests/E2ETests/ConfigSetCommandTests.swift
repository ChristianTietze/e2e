import Foundation
import Testing
@testable import e2e

@Suite("ConfigSetCommand")
struct ConfigSetCommandTests {
    @Test func `updateEnvFile replaces existing key`() {
        let content = "E2E_SSH_HOST=old.host\nE2E_SSH_USER=runner\n"
        let result = ConfigSetCommand.updateEnvFile(content: content, updates: [("E2E_SSH_HOST", "new.host")])
        #expect(result == "E2E_SSH_HOST=new.host\nE2E_SSH_USER=runner\n")
    }

    @Test func `updateEnvFile preserves comments and blank lines`() {
        let content = "# config\nE2E_SSH_HOST=old.host\n\n# more\nE2E_SSH_USER=runner\n"
        let result = ConfigSetCommand.updateEnvFile(content: content, updates: [("E2E_SSH_HOST", "new.host")])
        #expect(result == "# config\nE2E_SSH_HOST=new.host\n\n# more\nE2E_SSH_USER=runner\n")
    }

    @Test func `updateEnvFile appends new keys in canonical order`() {
        let content = "E2E_SSH_HOST=vm.local\n"
        let result = ConfigSetCommand.updateEnvFile(content: content, updates: [
            ("E2E_CONNECT_TIMEOUT", "10"),
            ("E2E_SSH_PORT", "2222"),
        ])
        #expect(result == "E2E_SSH_HOST=vm.local\nE2E_SSH_PORT=2222\nE2E_CONNECT_TIMEOUT=10\n")
    }

    @Test func `updateEnvFile handles empty file`() {
        let result = ConfigSetCommand.updateEnvFile(content: "", updates: [("E2E_SSH_HOST", "vm.local")])
        #expect(result == "E2E_SSH_HOST=vm.local\n")
    }

    @Test func `updateEnvFile preserves export prefix`() {
        let content = "export E2E_SSH_HOST=old.host\n"
        let result = ConfigSetCommand.updateEnvFile(content: content, updates: [("E2E_SSH_HOST", "new.host")])
        #expect(result == "export E2E_SSH_HOST=new.host\n")
    }

    @Test(arguments: [
        ("E2E_SSH_HOST", "vm.local", nil),
        ("E2E_SSH_PORT", "22", nil),
        ("E2E_SSH_PORT", "abc", "'E2E_SSH_PORT' requires an integer value"),
        ("E2E_SSH_PORT", "65535", nil),
        ("E2E_SSH_PORT", "0", "'E2E_SSH_PORT' requires an integer from 1 to 65535"),
        ("E2E_SSH_PORT", "65536", "'E2E_SSH_PORT' requires an integer from 1 to 65535"),
        ("E2E_CONNECT_TIMEOUT", "1", nil),
        ("E2E_CONNECT_TIMEOUT", "0", "'E2E_CONNECT_TIMEOUT' requires an integer of at least 1"),
        ("E2E_CLEAR_WORKER_OUT", "1", nil),
        ("E2E_CLEAR_WORKER_OUT", "0", nil),
        ("E2E_CLEAR_WORKER_OUT", "TRUE", nil),
        ("E2E_CLEAR_WORKER_OUT", "false", nil),
        ("E2E_CLEAR_WORKER_OUT", "yes", "'E2E_CLEAR_WORKER_OUT' requires a boolean value (0, 1, true, false)"),
        ("E2E_UNKNOWN", "anything", "unknown key 'E2E_UNKNOWN'"),
    ] as [(String, String, String?)])
    func `validate accepts typed values and names what is wrong otherwise`(key: String, value: String, error: String?) {
        #expect(ConfigSetCommand.validate(key: key, value: value) == error)
    }

    @Test func `interactive prompts show current values unquoted`() {
        var prompts: [String] = []

        let result = ConfigSetCommand.run(
            key: nil,
            value: nil,
            envFile: "/tmp/test.env",
            promptReader: answers(["", ""]),
            promptWriter: { prompts.append($0) },
            fileReader: { _ in "E2E_SSH_HOST=\"old.host\"\nE2E_SSH_USER='runner'\n" },
            fileWriter: { _, _ in }
        )

        #expect(result == 0)
        #expect(prompts == ["E2E_SSH_HOST [old.host]: ", "E2E_SSH_USER [runner]: ", "E2E_SSH_PORT: "])
    }

    @Test func `interactive writes only changed values and nothing when unchanged`() {
        var written: [String] = []
        func runInteractive(_ inputs: [String]) -> Int32 {
            ConfigSetCommand.run(
                key: nil,
                value: nil,
                envFile: "/tmp/test.env",
                promptReader: answers(inputs),
                promptWriter: { _ in },
                fileReader: { _ in "E2E_SSH_HOST=old.host\nE2E_SSH_USER=runner\n" },
                fileWriter: { _, content in written.append(content) }
            )
        }

        #expect(runInteractive(["", "runner", "2222"]) == 0)
        #expect(runInteractive(["", "runner"]) == 0)
        #expect(written == ["E2E_SSH_HOST=old.host\nE2E_SSH_USER=runner\nE2E_SSH_PORT=2222\n"])
    }

    @Test func `interactive rejects an invalid value without writing`() {
        var written: [String] = []
        var prompts: [String] = []

        let result = ConfigSetCommand.run(
            key: nil,
            value: nil,
            envFile: "/tmp/test.env",
            promptReader: answers(["new.host", "", "abc"]),
            promptWriter: { prompts.append($0) },
            fileReader: { _ in nil },
            fileWriter: { _, content in written.append(content) }
        )

        #expect(result == 1)
        #expect(prompts.last == "error: 'E2E_SSH_PORT' requires an integer value\n")
        #expect(written == [])
    }

    /// A prompt reader that returns `inputs` in order, then end of input.
    private func answers(_ inputs: [String]) -> () -> String? {
        var remaining = inputs[...]
        return { remaining.popFirst() }
    }
}
