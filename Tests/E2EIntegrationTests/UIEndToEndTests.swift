import Testing

@Suite("UI End-to-End")
struct UIEndToEndTests {
    private let e2e: EndToEndHarness
    private static let session = String(repeating: "a", count: 32)
    private static let unconfigured = ["E2E_SSH_HOST": ""]

    init() throws {
        e2e = try EndToEndHarness()
    }

    @Test(arguments: [
        (["check"], [:], Int32(1), "set E2E_SSH_HOST"),
        (["clik"], [:], Int32(2), "error: unknown UI action or option 'clik'\nRun `e2e ui --help` for usage.\n"),
        (["click", "--help"], [:], Int32(0), "e2e ui --session ID click (--id ID | --label LABEL | --point X Y)\n"),
        (["-e", "absent", "-t", "2", "--help"], [:], Int32(0), "Scoped status returns the last numbered receipt."),
        (["click", "--label", "Save"], [:], Int32(2), "error: expected a session ID. Use e2e ui --session ID click"),
        (["--session", "ABC", "stop"], [:], Int32(2), "error: invalid session ID. Use the ID returned by start.\n"),
        (["--session", session, "start", "--bundle-id", "test"], [:], Int32(2), "error: start does not take --session\n"),
        (["--session", session, "click", "--point", "NaN", "0"], [:], Int32(2), "error: expected e2e ui --session ID click"),
        (["--session", session, "key", "command+q"], [:], Int32(2), "error: expected e2e ui --session ID key CHORD"),
        (["--session", session, "type", "--help"], unconfigured, Int32(1), "set E2E_SSH_HOST"),
        (["start", "--bundle-id", "test", "--", "--help"], unconfigured, Int32(1), "set E2E_SSH_HOST"),
    ] as [([String], [String: String], Int32, String)])
    func `ui rejects malformed actions and missing config without contacting the guest`(
        arguments: [String],
        environment: [String: String],
        exitCode: Int32,
        diagnostic: String
    ) async throws {
        let result = try await e2e.run(["ui"] + arguments, environment: environment.isEmpty ? Self.unconfigured : environment)

        #expect(result.exitCode == exitCode)
        #expect(result.stderr.contains(diagnostic))
        #expect(result.phases == [])
    }

    @Test(arguments: [
        (["check"], ["check"], nil),
        (["-t", "9", "status"], ["status"], nil),
        (["--session", session, "type", "--help"], ["type", "--help"], session),
        (["--session", session, "click", "--point", "10", "20.5"], ["click", "--point", "10", "20.5"], session),
        (["start", "--bundle-id", "test", "--", "--help"], ["start", "--bundle-id", "test", "--", "--help"], nil),
    ] as [([String], [String], String?)])
    func `ui sends the action and its operands to the guest`(
        arguments: [String],
        args: [String],
        session: String?
    ) async throws {
        let result = try await e2e.run(["ui"] + arguments)

        #expect(result.exitCode == 0)
        #expect(result.phases == ["ui"])
        let request = try #require(result.fakeCalls.first?.request)
        #expect(request.args == args)
        if let session {
            #expect(request.session == session)
        }
    }

    @Test(arguments: [
        (["FAKE_UI_REPLY": #"{"session": "s", "error": "No active session"}"#], Int32(1), #""error": "No active session""#),
        (["FAKE_FAIL_PHASE": "ui", "FAKE_FAIL_CODE": "255"], Int32(255), "Guest unreachable."),
    ])
    func `ui exits one for a guest error and forwards ssh failures`(
        environment: [String: String],
        exitCode: Int32,
        diagnostic: String
    ) async throws {
        let result = try await e2e.run(["ui", "status"], environment: environment)

        #expect(result.exitCode == exitCode)
        #expect((result.stdout + result.stderr).contains(diagnostic))
    }
}
