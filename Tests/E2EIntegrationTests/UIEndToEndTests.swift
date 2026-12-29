import Foundation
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
        (["check"], Int32(1), "set E2E_SSH_HOST"),
        (["clik"], Int32(2), "error: unknown UI action or option 'clik'\nRun `e2e ui --help` for usage.\n"),
        (["start", "--help"], Int32(0), "e2e ui start [--request-id KEY] (--bundle-id ID | --app WORKER_PATH) [--idle SECONDS] [-- ARGS...]\n"),
        (["click", "--help"], Int32(0), "e2e ui --session ID click [--secondary] (--id IDENTIFIER | --text TEXT | --point X Y) [--screenshot]\n"),
        (["click", "--help"], Int32(0), "\n--secondary sends a secondary click (right-click) instead of a primary click.\n"),
        (["click", "--help"], Int32(0), "\n--point X Y clicks X and Y points from the top-left corner of the app's first window.\n"),
        (["click", "--help"], Int32(0), """
            A successful input reply includes ok, session, and request. When capture and transfer
            succeed, screenshot is the absolute PNG path. A capture or transfer failure after delivery adds
            screenshotError and still exits 0.
            """),
        (["type", "--help"], Int32(0), "type TEXT [--screenshot]"),
        (["key", "--help"], Int32(0), "key CHORD [--screenshot]"),
        (["key", "--help"], Int32(0), "up, down, left, right, home, end, pageup or pagedown)"),
        (["hover", "--help"], Int32(0), "e2e ui --session ID hover (--id IDENTIFIER | --text TEXT | --point X Y | --from X Y --to X Y [--steps N]) [--screenshot]\n"),
        (["hover", "--label", "Row"], Int32(2), "error: expected a session ID. Use e2e ui --session ID hover"),
        (["--session", session, "hover", "--label", "Row"], Int32(2), "--label"),
        (["--session", session, "hover"], Int32(2), "error: expected e2e ui --session ID hover"),
        (["--session", session, "hover", "--secondary", "--id", "Row"], Int32(2), "error: expected e2e ui --session ID hover"),
        (["--session", session, "hover", "--point", "10"], Int32(2), "error: expected e2e ui --session ID hover"),
        (["--session", session, "hover", "--from", "1", "2"], Int32(2), "error: expected e2e ui --session ID hover"),
        (["--session", session, "hover", "--from", "1", "2", "--to", "3", "nan"], Int32(2), "error: expected e2e ui --session ID hover"),
        (["--session", session, "hover", "--from", "1", "2", "--to", "3", "4", "--steps", "0"], Int32(2), "error: expected e2e ui --session ID hover"),
        (["--session", session, "hover", "--from", "1", "2", "--to", "3", "4", "--steps", "101"], Int32(2), "error: expected e2e ui --session ID hover"),
        (["--session", session, "hover", "--from", "1", "2", "--to", "3", "4", "--steps", "05"], Int32(2), "error: expected e2e ui --session ID hover"),
        (["--session", session, "hover", "--from", "1", "2", "--to", "3", "4", "--steps", "+5"], Int32(2), "error: expected e2e ui --session ID hover"),
        (["--session", session, "hover", "--from", "1", "2", "--to", "3", "4", "--steps"], Int32(2), "error: expected e2e ui --session ID hover"),
        (["--session", session, "hover", "--point", "1", "2", "--steps", "3"], Int32(2), "error: expected e2e ui --session ID hover"),
        (["scroll", "--help"], Int32(0), "e2e ui --session ID scroll (--id IDENTIFIER | --text TEXT | --point X Y) --by DX DY [--screenshot]\n"),
        (["--session", session, "scroll", "--id", "Row"], Int32(2), "error: expected e2e ui --session ID scroll"),
        (["--session", session, "scroll", "--by", "0", "-10"], Int32(2), "error: expected e2e ui --session ID scroll"),
        (["--session", session, "scroll", "--id", "Row", "--by", "-10"], Int32(2), "error: expected e2e ui --session ID scroll"),
        (["--session", session, "scroll", "--point", "10", "--by", "0", "-10"], Int32(2), "error: expected e2e ui --session ID scroll"),
        (["--session", session, "scroll", "--secondary", "--id", "Row", "--by", "0", "-10"], Int32(2), "error: expected e2e ui --session ID scroll"),
        (["--session", session, "scroll", "--label", "Row", "--by", "0", "-10"], Int32(2), "--label"),
        (["--session", session, "scroll", "--id", "Row", "--by", "0", "10001"], Int32(2), "error: scroll takes whole points from -10000 to 10000 in --by DX DY"),
        (["--session", session, "scroll", "--id", "Row", "--by", "-10001", "0"], Int32(2), "error: scroll takes whole points from -10000 to 10000 in --by DX DY"),
        (["--session", session, "scroll", "--id", "Row", "--by", "0", "-1e10"], Int32(2), "error: scroll takes whole points from -10000 to 10000 in --by DX DY"),
        (["--session", session, "scroll", "--id", "Row", "--by", "0", "1.5"], Int32(2), "error: scroll takes whole points from -10000 to 10000 in --by DX DY"),
        (["drag", "--help"], Int32(0), "drag --from X Y --to X Y [--screenshot]"),
        (["--help"], Int32(0), "screenshotError"),
        (["read", "--help"], Int32(0), "\n--text matches an element whose title or label equals TEXT, ignoring surrounding whitespace;\nits value is not compared. "),
        (["-e", "absent", "-t", "2", "--help"], Int32(0), "Scoped status returns the\nlast request, its receipt and outcome"),
        (["--json-refusals", "--help"], Int32(0), "Use --json-refusals before the action"),
        (["click", "--text", "Save"], Int32(2), "error: expected a session ID. Use e2e ui --session ID click"),
        (["--session", "ABC", "stop"], Int32(2), "error: invalid session ID. Use the ID returned by start.\n"),
        (["--session", session, "start", "--bundle-id", "test"], Int32(2), "error: start does not take --session\n"),
        (["--session", session, "click", "--point", "NaN", "0"], Int32(2), "error: expected e2e ui --session ID click"),
        (["--session", session, "click", "--secondary"], Int32(2), "error: expected e2e ui --session ID click [--secondary] (--id IDENTIFIER | --text TEXT | --point X Y) [--screenshot]\n"),
        (["--session", session, "click", "--secondary", "--secondary", "--id", "Row"], Int32(2), "error: expected e2e ui --session ID click"),
        (["--session", session, "click", "--id", "Row", "--secondary"], Int32(2), "error: expected e2e ui --session ID click"),
        (["--session", session, "click", "--secondary", "--point", "NaN", "0"], Int32(2), "error: expected e2e ui --session ID click"),
        (["--session", session, "read", "--secondary", "--id", "Row"], Int32(2), "error: read does not take --secondary\n"),
        (["--session", session, "drag", "--from", "12", "30", "--to", "inf", "30"], Int32(2), "error: expected e2e ui --session ID drag"),
        (["--session", session, "drag", "--to", "12", "30", "--from", "45", "30"], Int32(2), "error: expected e2e ui --session ID drag"),
        (["--session", session, "key", "command+q"], Int32(2), "error: expected e2e ui --session ID key CHORD"),
        (["--session", session, "key", "up+cmd"], Int32(2), "error: expected e2e ui --session ID key CHORD"),
        (["--session", session, "stop", "--force"], Int32(2), "error: expected e2e ui --session ID stop [--quit]\n"),
        (["--session", session, "abort", "--force"], Int32(2), "error: expected e2e ui --session ID abort [--quit]\n"),
        (["stop", "--help"], Int32(0), "The app keeps running on the worker, unless --quit"),
        (["--session", session, "type", "--help"], Int32(1), "set E2E_SSH_HOST"),
        (["--session", session, "type", "--screenshot", "text"], Int32(2), "error: expected e2e ui --session ID type TEXT"),
        (["--session", session, "type", "text", "--screenshot", "--screenshot"], Int32(2), "error: expected e2e ui --session ID type TEXT"),
        (["start", "--bundle-id", "test", "--", "--help"], Int32(1), "set E2E_SSH_HOST"),
    ] as [([String], Int32, String)])
    func `ui rejects malformed actions and missing config without contacting the worker`(
        arguments: [String],
        exitCode: Int32,
        diagnostic: String
    ) async throws {
        let result = try await e2e.run(["ui"] + arguments, environment: Self.unconfigured)

        #expect(result.exitCode == exitCode)
        #expect(result.stderr.contains(diagnostic))
        #expect(result.phases == [])
    }

    @Test(arguments: [
        (["check"], ["check"], nil),
        (["-t", "9", "status"], ["status"], nil),
        (["--connect-timeout", "9", "status"], ["status"], nil),
        (["--session", session, "type", "--help"], ["type", "--help"], session),
        (["--session", session, "type", "--screenshot"], ["type", "--screenshot"], session),
        (["--session", session, "type", "text", "--screenshot"], ["type", "text", "--screenshot"], session),
        (["--session", session, "type", "--screenshot", "--screenshot"], ["type", "--screenshot", "--screenshot"], session),
        (["--session", session, "key", "pagedown"], ["key", "pagedown"], session),
        (["--session", session, "key", "cmd+opt+down"], ["key", "cmd+opt+down"], session),
        (["--session", session, "click", "--point", "10", "20.5"], ["click", "--point", "10", "20.5"], session),
        (["--session", session, "drag", "--from", "12", "30.5", "--to", "45", "30.5"], ["drag", "--from", "12", "30.5", "--to", "45", "30.5"], session),
        (["--session", session, "click", "--id", "Row"], ["click", "--id", "Row"], session),
        (["--session", session, "click", "--secondary", "--id", "Row"], ["click", "--secondary", "--id", "Row"], session),
        (["--session", session, "click", "--secondary", "--text", "Revert"], ["click", "--secondary", "--text", "Revert"], session),
        (["--session", session, "click", "--secondary", "--point", "10", "20.5"], ["click", "--secondary", "--point", "10", "20.5"], session),
        (["start", "--bundle-id", "test", "--", "--help", "--screenshot"], ["start", "--bundle-id", "test", "--", "--help", "--screenshot"], nil),
        (
            ["start", "--request-id", "retry key", "--app", "/Apps/Test App.app", "--idle", "42", "--", "--request-id", "app value"],
            ["start", "--request-id", "retry key", "--app", "/Apps/Test App.app", "--idle", "42", "--", "--request-id", "app value"],
            nil
        ),
    ] as [([String], [String], String?)])
    func `ui sends the action and its operands to the worker`(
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
        ["click", "--id", "--screenshot"],
        ["click", "--text", "--screenshot"],
        ["click", "--id", "--screenshot", "--screenshot"],
        ["click", "--text", "--screenshot", "--screenshot"],
        ["click", "--point", "10", "20.5", "--screenshot"],
        ["click", "--secondary", "--id", "Row", "--screenshot"],
        ["click", "--secondary", "--text", "Revert", "--screenshot"],
        ["click", "--secondary", "--point", "10", "20.5", "--screenshot"],
        ["key", "cmd+x", "--screenshot"],
        ["hover", "--id", "Row"],
        ["hover", "--text", "--screenshot"],
        ["hover", "--point", "10", "20.5", "--screenshot"],
        ["hover", "--from", "12", "30.5", "--to", "45", "30.5"],
        ["hover", "--from", "12", "30.5", "--to", "45", "30.5", "--steps", "100", "--screenshot"],
        ["scroll", "--id", "Row", "--by", "0", "-10000"],
        ["scroll", "--text", "--by", "--by", "10000", "0"],
        ["scroll", "--point", "10", "20.5", "--by", "-5", "120", "--screenshot"],
        ["drag", "--from", "12", "30.5", "--to", "45", "30.5", "--screenshot"],
    ])
    func `ui sends complete screenshot invocations and literal selector operands`(action: [String]) async throws {
        let result = try await e2e.run(["ui", "--session", Self.session] + action)

        #expect(result.exitCode == 0)
        #expect(result.phases == ["ui"])
        let request = try #require(result.fakeCalls.first?.request)
        #expect(request.args == action)
        #expect(request.session == Self.session)
    }

    @Test(arguments: [
        ["--screenshot", "click", "--id", "Row"],
        ["click", "--screenshot", "--secondary", "--id", "Row"],
        ["click", "--id", "Row", "--screenshot", "--screenshot"],
        ["click", "--point", "10", "--screenshot", "20"],
        ["key", "--screenshot", "cmd+x"],
        ["key", "cmd+x", "--screenshot", "--screenshot"],
        ["drag", "--from", "12", "30", "--screenshot", "--to", "45", "30"],
        ["drag", "--from", "12", "30", "--to", "45", "30", "--screenshot", "--screenshot"],
        ["observe", "--screenshot"],
        ["read", "--text", "Row", "--screenshot"],
    ])
    func `ui rejects misplaced repeated and unsupported screenshot options before looking up the worker`(action: [String]) async throws {
        let result = try await e2e.run(["ui", "--session", Self.session] + action, environment: Self.unconfigured)

        #expect(result.exitCode == 2)
        #expect(result.stderr.contains("error:"))
        #expect(result.phases == [])
    }

    @Test(arguments: [#""invalid%base64""#, "null", "{}"])
    func `ui preserves a delivered input receipt when the screenshot cannot be decoded`(pngJSON: String) async throws {
        let result = try await e2e.run(
            ["ui", "--session", Self.session, "type", "Hello", "--screenshot"],
            environment: ["FAKE_UI_REPLY": #"{"ok": "ok", "session": "\#(Self.session)", "request": 3, "png": \#(pngJSON)}"#]
        )

        #expect(result.exitCode == 0)
        #expect(result.stderr == "")
        let reply = try #require(JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
        #expect(reply["ok"] as? String == "ok")
        #expect(reply["session"] as? String == Self.session)
        #expect(reply["request"] as? Int == 3)
        #expect((reply["screenshotError"] as? String)?.hasPrefix("Could not save screenshot:") == true)
        #expect(reply["png"] == nil)
        #expect(reply["screenshot"] == nil)
    }

    @Test(arguments: [
        (0, nil),
        (1, "answered"),
        (1, "unknown"),
    ] as [(Int, String?)])
    func `ui recovery argv for an ended runner selects the originating worker login`(
        request: Int,
        outcome: String?
    ) async throws {
        let e2e = try EndToEndHarness(includeDefaultWorkerLogin: false)
        let envPath = "workers/test worker.env"
        let envFile = e2e.hostRoot.appendingPathComponent(envPath)
        try FileManager.default.createDirectory(at: envFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "E2E_SSH_USER=alternate\nE2E_SSH_HOST=alternate.local\nE2E_CONNECT_TIMEOUT=8\n"
            .write(to: envFile, atomically: true, encoding: .utf8)

        var wireReply: [String: Any] = [
            "refusal": ["code": "runner_ended", "message": "Test runner ended"],
            "session": Self.session, "request": request, "submitted": false,
        ]
        if let outcome { wireReply["outcome"] = outcome }
        let result = try await e2e.run(
            ["ui", "-e", envPath, "--session", Self.session, "-t", "12", "--json-refusals", "observe", "--tree-only"],
            environment: ["FAKE_UI_REPLY": String(decoding: try JSONSerialization.data(withJSONObject: wireReply), as: UTF8.self)]
        )

        #expect(result.exitCode == 1)
        #expect(result.stderr == "")
        let prefix = ["e2e", "ui", "--env-file", envPath, "--connect-timeout", "12", "--session", Self.session]
        let stop: [String: Any] = [
            "kind": "command", "argv": prefix + ["stop"], "purpose": "Collect evidence from the ended test runner; add --quit to quit the app, which may still be running",
            "destructive": false, "when": "same_request_ended",
        ]
        var actions: [[String: Any]] = []
        if outcome == "unknown" {
            actions = [
                ["kind": "command", "argv": prefix + ["status"], "purpose": "Check for the receipt for request 1",
                 "destructive": false, "when": "always"],
                ["kind": "inspect_app", "purpose": "Inspect the app on the worker to verify the effect of request 1",
                 "destructive": false, "when": "request_unresolved"],
            ]
        }
        actions.append(stop)
        var expected: [String: Any] = [
            "refusal": ["code": "runner_ended", "message": "Test runner ended"],
            "session": Self.session, "request": request, "submitted": false,
            "cwd": e2e.hostRoot.path, "actions": actions,
        ]
        if let outcome { expected["outcome"] = outcome }
        var reply = try #require(JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
        let cwd = try #require(reply["cwd"] as? String)
        reply["cwd"] = URL(fileURLWithPath: cwd).resolvingSymlinksInPath().path
        #expect(reply as NSDictionary == expected as NSDictionary)

        let argv = try #require((reply["actions"] as? [[String: Any]])?.last?["argv"] as? [String])
        let recovery = try await e2e.run(Array(argv.dropFirst()))
        #expect(recovery.exitCode == 0)
        let originalCall = try #require(result.fakeCalls.first)
        let recoveryCall = try #require(recovery.fakeCalls.first)
        #expect(recoveryCall.request?.args == ["stop"])
        #expect(recoveryCall.request?.session == Self.session)
        #expect(originalCall.argv.dropLast() == recoveryCall.argv.dropLast())
        #expect(recoveryCall.argv.dropLast().last == "alternate@alternate.local")
        #expect(recoveryCall.argv.dropLast().contains("ConnectTimeout=12"))
    }

    @Test(arguments: [false, true])
    func `ui preserves driver error receipts and ssh diagnostics with or without JSON refusals`(optedIn: Bool) async throws {
        let flags = optedIn ? ["--json-refusals"] : []
        let arguments = ["ui"] + flags + ["--session", Self.session, "click", "--id", "Missing"]
        let rejected = try await e2e.run(
            arguments,
            environment: ["FAKE_UI_REPLY": #"{"error": "No matching element", "session": "\#(Self.session)", "request": 7}"#]
        )

        #expect(rejected.exitCode == 1)
        #expect(rejected.stderr == "")
        let receipt = try #require(JSONSerialization.jsonObject(with: Data(rejected.stdout.utf8)) as? NSDictionary)
        #expect(receipt == ["error": "No matching element", "session": Self.session, "request": 7] as NSDictionary)

        let disconnected = try await e2e.run(arguments, environment: ["FAKE_FAIL_PHASE": "ui", "FAKE_FAIL_CODE": "255"])
        #expect(disconnected.exitCode == 255)
        #expect(disconnected.stdout == "")
        #expect(disconnected.stderr == "Worker unreachable. Verify the worker is running and reachable at E2E_SSH_HOST.\n")
    }

    @Test(arguments: [SIGINT, SIGTERM])
    func `a signal to ui reaches its client and the client's ssh, and ui exits with 128 plus the signal`(signal: Int32) async throws {
        let run = try e2e.start(["ui", "status"], environment: ["FAKE_UI_WAIT_FILE": e2e.hostRoot.appendingPathComponent("never").path])
        let deadline = Date().addingTimeInterval(60)
        while try e2e.fakeCallsSoFar().isEmpty, Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let ssh = try #require(try e2e.fakeCallsSoFar().first?.pid)
        run.send(signal)
        let result = try await run.finish()
        let sshEnds = Date().addingTimeInterval(1)
        while EndToEndHarness.isRunning(ssh), Date() < sshEnds {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(!EndToEndHarness.isRunning(ssh))
        #expect(result.exitCode == 128 + signal)
    }
}
