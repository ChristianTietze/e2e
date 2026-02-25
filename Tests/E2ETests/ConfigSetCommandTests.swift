import Foundation
import Testing
@testable import e2e

@Suite("ConfigSetCommand")
struct ConfigSetCommandTests {
    @Test func `updateDotenv replaces existing key`() {
        let content = "E2E_SSH_HOST=old.host\nE2E_SSH_USER=runner\n"
        let result = ConfigSetCommand.updateDotenv(content: content, updates: [("E2E_SSH_HOST", "new.host")])
        #expect(result == "E2E_SSH_HOST=new.host\nE2E_SSH_USER=runner\n")
    }

    @Test func `updateDotenv preserves comments and blank lines`() {
        let content = "# config\nE2E_SSH_HOST=old.host\n\n# more\nE2E_SSH_USER=runner\n"
        let result = ConfigSetCommand.updateDotenv(content: content, updates: [("E2E_SSH_HOST", "new.host")])
        #expect(result == "# config\nE2E_SSH_HOST=new.host\n\n# more\nE2E_SSH_USER=runner\n")
    }

    @Test func `updateDotenv appends new keys in canonical order`() {
        let content = "E2E_SSH_HOST=vm.local\n"
        let result = ConfigSetCommand.updateDotenv(content: content, updates: [
            ("E2E_TIMEOUT_SSH", "10"),
            ("E2E_SSH_PORT", "2222"),
        ])
        #expect(result == "E2E_SSH_HOST=vm.local\nE2E_SSH_PORT=2222\nE2E_TIMEOUT_SSH=10\n")
    }

    @Test func `updateDotenv handles empty file`() {
        let result = ConfigSetCommand.updateDotenv(content: "", updates: [("E2E_SSH_HOST", "vm.local")])
        #expect(result == "E2E_SSH_HOST=vm.local\n")
    }

    @Test func `updateDotenv preserves export prefix`() {
        let content = "export E2E_SSH_HOST=old.host\n"
        let result = ConfigSetCommand.updateDotenv(content: content, updates: [("E2E_SSH_HOST", "new.host")])
        #expect(result == "export E2E_SSH_HOST=new.host\n")
    }

    @Test func `parseDotenvKeys strips quotes from values`() {
        let content = """
        E2E_SSH_HOST="vm.local"
        E2E_SSH_USER='runner'
        E2E_SSH_PORT=2222
        """
        let result = ConfigSetCommand.parseDotenvKeys(content: content)
        #expect(result.count == 3)
        #expect(result[0] == (key: "E2E_SSH_HOST", value: "vm.local"))
        #expect(result[1] == (key: "E2E_SSH_USER", value: "runner"))
        #expect(result[2] == (key: "E2E_SSH_PORT", value: "2222"))
    }

    @Test func `validate accepts string values`() {
        #expect(ConfigSetCommand.validate(key: "E2E_SSH_HOST", value: "vm.local") == nil)
    }

    @Test func `validate accepts integer values`() {
        #expect(ConfigSetCommand.validate(key: "E2E_SSH_PORT", value: "22") == nil)
    }

    @Test func `validate rejects non-integer for port`() {
        #expect(ConfigSetCommand.validate(key: "E2E_SSH_PORT", value: "abc") != nil)
    }

    @Test func `validate accepts boolean values`() {
        #expect(ConfigSetCommand.validate(key: "E2E_CLEAR_GUEST_OUT", value: "1") == nil)
        #expect(ConfigSetCommand.validate(key: "E2E_CLEAR_GUEST_OUT", value: "true") == nil)
        #expect(ConfigSetCommand.validate(key: "E2E_CLEAR_GUEST_OUT", value: "0") == nil)
        #expect(ConfigSetCommand.validate(key: "E2E_CLEAR_GUEST_OUT", value: "false") == nil)
    }

    @Test func `validate rejects non-boolean for clear-guest-out`() {
        #expect(ConfigSetCommand.validate(key: "E2E_CLEAR_GUEST_OUT", value: "yes") != nil)
    }

    @Test func `validate returns error for unknown key`() {
        #expect(ConfigSetCommand.validate(key: "E2E_UNKNOWN", value: "anything") != nil)
    }

    @Test func `run writes single key to file`() {
        var written: (path: String, content: String)?
        let result = ConfigSetCommand.run(
            key: "E2E_SSH_HOST",
            value: "new.host",
            envFile: "/tmp/test.env",
            promptWriter: { _ in },
            fileReader: { _ in "E2E_SSH_HOST=old.host\n" },
            fileWriter: { path, content in written = (path, content) }
        )
        #expect(result == 0)
        #expect(written?.path == "/tmp/test.env")
        #expect(written?.content == "E2E_SSH_HOST=new.host\n")
    }

    @Test func `run returns 2 for unknown key`() {
        let result = ConfigSetCommand.run(
            key: "E2E_UNKNOWN",
            value: "anything",
            envFile: "/tmp/test.env",
            promptWriter: { _ in },
            fileReader: { _ in nil },
            fileWriter: { _, _ in }
        )
        #expect(result == 2)
    }

    @Test func `run returns 1 for invalid value`() {
        let result = ConfigSetCommand.run(
            key: "E2E_SSH_PORT",
            value: "abc",
            envFile: "/tmp/test.env",
            promptWriter: { _ in },
            fileReader: { _ in nil },
            fileWriter: { _, _ in }
        )
        #expect(result == 1)
    }

    @Test func `run creates missing file`() {
        var written: (path: String, content: String)?
        let result = ConfigSetCommand.run(
            key: "E2E_SSH_HOST",
            value: "vm.local",
            envFile: "/tmp/new.env",
            promptWriter: { _ in },
            fileReader: { _ in nil },
            fileWriter: { path, content in written = (path, content) }
        )
        #expect(result == 0)
        #expect(written?.path == "/tmp/new.env")
        #expect(written?.content == "E2E_SSH_HOST=vm.local\n")
    }

    @Test func `interactive prompts with current defaults`() {
        var prompts: [String] = []
        var inputIndex = 0
        let inputs = Array(repeating: "", count: 15)

        let result = ConfigSetCommand.run(
            key: nil,
            value: nil,
            envFile: "/tmp/test.env",
            promptReader: {
                guard inputIndex < inputs.count else { return nil }
                let input = inputs[inputIndex]
                inputIndex += 1
                return input
            },
            promptWriter: { prompts.append($0) },
            fileReader: { _ in "E2E_SSH_HOST=old.host\nE2E_SSH_USER=runner\n" },
            fileWriter: { _, _ in }
        )
        #expect(result == 0)
        #expect(prompts[0] == "E2E_SSH_HOST [old.host]: ")
        #expect(prompts[1] == "E2E_SSH_USER [runner]: ")
        #expect(prompts[2] == "E2E_SSH_PORT: ")
    }

    @Test func `interactive writes only changed values`() {
        var written: (path: String, content: String)?
        var inputIndex = 0
        let inputs = ["new.host"] + Array(repeating: "", count: 14)

        let result = ConfigSetCommand.run(
            key: nil,
            value: nil,
            envFile: "/tmp/test.env",
            promptReader: {
                guard inputIndex < inputs.count else { return nil }
                let input = inputs[inputIndex]
                inputIndex += 1
                return input
            },
            promptWriter: { _ in },
            fileReader: { _ in "E2E_SSH_HOST=old.host\nE2E_SSH_USER=runner\n" },
            fileWriter: { path, content in written = (path, content) }
        )
        #expect(result == 0)
        #expect(written?.content == "E2E_SSH_HOST=new.host\nE2E_SSH_USER=runner\n")
    }

    @Test func `interactive with no changes does not write`() {
        var writeCount = 0
        var inputIndex = 0
        let inputs = Array(repeating: "", count: 15)

        let result = ConfigSetCommand.run(
            key: nil,
            value: nil,
            envFile: "/tmp/test.env",
            promptReader: {
                guard inputIndex < inputs.count else { return nil }
                let input = inputs[inputIndex]
                inputIndex += 1
                return input
            },
            promptWriter: { _ in },
            fileReader: { _ in "E2E_SSH_HOST=old.host\n" },
            fileWriter: { _, _ in writeCount += 1 }
        )
        #expect(result == 0)
        #expect(writeCount == 0)
    }
}
