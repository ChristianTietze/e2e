import Foundation

private enum UIAction: String, CaseIterable {
    case check, start, status, observe, click, hover, scroll, drag, read, type, key, relaunch, stop, abort

    static let screenshotHelp = """
        Add --screenshot after the operands of click, hover, scroll, drag, type or key to capture the first
        available window after input. A successful input reply includes ok, session, and request. When capture and transfer
        succeed, screenshot is the absolute PNG path. A capture or transfer failure after delivery adds
        screenshotError and still exits 0.
        After a screenshotError, use observe to inspect the window without repeating the input. If capture is
        still in progress, retry observe once it finishes or use abort if capture stays stuck.
        """

    static let quitHelp = """
        force-quits it: its unsaved changes are lost. It works even after the test runner has ended. When the app
        may still be running, the session ends all the same and the reply has quitError.
        """

    var supportsScreenshot: Bool {
        switch self {
        case .click, .hover, .scroll, .drag, .type, .key: return true
        default: return false
        }
    }

    var usage: String {
        switch self {
        case .start: return "start [--request-id KEY] (--bundle-id ID | --app WORKER_PATH) [--idle SECONDS] [-- ARGS...]"
        case .observe: return "observe [--tree-only]"
        case .click: return "click [--secondary] (--id IDENTIFIER | --text TEXT | --point X Y) [--screenshot]"
        case .hover: return "hover (--id IDENTIFIER | --text TEXT | --point X Y | --from X Y --to X Y [--steps N]) [--screenshot]"
        case .scroll: return "scroll (--id IDENTIFIER | --text TEXT | --point X Y) --by DX DY [--screenshot]"
        case .drag: return "drag --from X Y --to X Y [--screenshot] (points from the first window’s top-left)"
        case .read: return "read (--id IDENTIFIER | --text TEXT)"
        case .type: return "type TEXT [--screenshot]"
        case .stop, .abort: return "\(rawValue) [--quit]"
        case .key: return "key CHORD [--screenshot]  (cmd+, shift+, ctrl+, opt+ with a character, return, tab, escape, delete, up, down, left, right, home, end, pageup or pagedown)"
        default: return rawValue
        }
    }

    var scope: String {
        switch self {
        case .check, .start: return ""
        case .status: return "[--session ID] "
        default: return "--session ID "
        }
    }

    var synopsis: String { "e2e ui " + scope + usage }

    var help: String {
        let selectors = """
            --id matches the accessibility identifier exactly.
            --text matches an element whose title or label equals TEXT, ignoring surrounding whitespace;
            its value is not compared. observe --tree-only prints both as title: and label:.
            """
        let several = """
            A selector that matches several elements sends no input and lists up to five matches by identifier,
            title and label: only matches in windows when any lies in a window, the rest as (N more not shown).
            """
        switch self {
        case .start:
            return synopsis + "\n\n"
                + "Retry an uncertain start with the same --request-id and launch options on the same worker login.\n"
                + "Use the session ID returned on stdout. Choose a fresh key for each new session.\n"
                + "The worker remembers the key until stop or abort collects the archive and releases the session."
        case .click:
            return synopsis + "\n\n" + selectors
                + "\n--point X Y clicks X and Y points from the top-left corner of the app's first window.\n"
                + "--secondary sends a secondary click (right-click) instead of a primary click.\n"
                + "Choose an item of the context menu it opens with click --text. An item the menu bar also has,\n"
                + "such as Cut or Copy, matches twice; click the context menu's one with --id and the identifier\n"
                + "the error lists for it in a window.\n" + several + "\n\n" + Self.screenshotHelp
        case .hover:
            return synopsis + "\n\nMoves the pointer without pressing a button.\n\n" + selectors
                + "\n--point X Y, --from X Y and --to X Y count points from the top-left corner of the app's first window.\n"
                + "--from X Y --to X Y moves to the first point and from there to the second in N equal steps, 1 to 100,\n"
                + "10 without --steps. Every step takes about 0.15 seconds, so more steps move more slowly.\n"
                + several + "\n\n" + Self.screenshotHelp
        case .scroll:
            return synopsis + "\n\nScrolls with the pointer over the middle of the element or over the point.\n\n" + selectors
                + "\n--point X Y counts points from the top-left corner of the app's first window.\n"
                + "--by DX DY is the amount in whole points, each from -10000 to 10000. A negative DY shows content\n"
                + "further down, a negative DX content further to the right.\n"
                + several + "\n\n" + Self.screenshotHelp
        case .read:
            return synopsis + "\n\n" + selectors + "\n" + several
                + "\nread returns the first non-empty of the element's value, title and label."
        case .stop:
            return synopsis + "\n\n"
                + "Ends the session and brings its archive back. The app keeps running on the worker, unless --quit\n"
                + Self.quitHelp
        case .abort:
            return synopsis + "\n\n"
                + "Ends the test runner without a request, then the session, and brings its archive back. The app keeps\n"
                + "running on the worker, unless --quit\n" + Self.quitHelp
        default:
            return supportsScreenshot ? synopsis + "\n\n" + Self.screenshotHelp : synopsis
        }
    }

    func accepts(_ operands: [String]) throws(CLI.UsageError) -> Bool {
        switch self {
        case .observe: return operands.isEmpty || operands == ["--tree-only"]
        case .check, .status, .relaunch: return operands.isEmpty
        case .stop, .abort: return operands.isEmpty || operands == ["--quit"]
        case .type: return operands.count == 1
        case .key:
            return operands.count == 1 && operands[0].range(
                of: #"^(?:(?:cmd|shift|ctrl|opt)\+)*(?:return|tab|escape|delete|up|down|left|right|home|end|pageup|pagedown|[^+])\z"#,
                options: .regularExpression
            ) != nil
        case .drag:
            return Self.isLine(operands[...])
        case .hover:
            guard operands.first == "--from" else { return try Self.isTarget(operands[...], allowsPoint: true) }
            guard operands.count == 8 else { return Self.isLine(operands[...]) }
            return Self.isLine(operands.prefix(6)) && operands[6] == "--steps"
                && operands[7].range(of: #"^(?:[1-9][0-9]?|100)\z"#, options: .regularExpression) != nil
        case .scroll:
            guard operands.count >= 3, operands[operands.count - 3] == "--by" else { return false }
            guard operands.suffix(2).allSatisfy({
                $0.range(of: #"^-?(?:0|[1-9][0-9]{0,3}|10000)\z"#, options: .regularExpression) != nil
            }) else {
                throw CLI.UsageError(message: "scroll takes whole points from -10000 to 10000 in --by DX DY")
            }
            return try Self.isTarget(operands.dropLast(3), allowsPoint: true)
        case .click, .read:
            let secondary = operands.first == "--secondary"
            if secondary, self == .read {
                throw CLI.UsageError(message: "read does not take --secondary")
            }
            return try Self.isTarget(operands.dropFirst(secondary ? 1 : 0), allowsPoint: self == .click)
        case .start:
            return Self.isLaunch(operands.prefix { $0 != "--" })
        }
    }

    /// Whether the operands before the fixture separator are what the worker's parser takes: known options with a value each,
    /// at least one whole second, at most one nonempty request ID, and either a bundle ID or an app.
    private static func isLaunch(_ operands: ArraySlice<String>) -> Bool {
        var rest = operands
        var names: [String] = []
        while let option = rest.popFirst() {
            let name = String(option.prefix { $0 != "=" })
            guard ["--bundle-id", "--app", "--idle", "--request-id"].contains(name),
                  let value = option == name ? rest.popFirst() : String(option.dropFirst(name.count + 1)),
                  option != name || !value.hasPrefix("-"), name != "--idle" || Int(value).map({ $0 > 0 }) == true,
                  name != "--request-id" || (!value.isEmpty && !names.contains(name)) else { return false }
            names.append(name)
        }
        return names.contains("--bundle-id") != names.contains("--app")
    }

    /// Whether the operands are `--id IDENTIFIER`, `--text TEXT` or, where allowed, `--point X Y`.
    private static func isTarget(_ operands: ArraySlice<String>, allowsPoint: Bool) throws(CLI.UsageError) -> Bool {
        for index in stride(from: operands.startIndex, to: operands.endIndex, by: 2) {
            try RetiredName.refuseFlag(operands[index], in: .uiSelector)
        }
        if allowsPoint, operands.first == "--point" {
            return operands.count == 3 && operands.dropFirst().allSatisfy(isCoordinate)
        }
        return operands.count == 2 && ["--id", "--text"].contains(operands.first)
    }

    /// Whether the operands are `--from X Y --to X Y`.
    private static func isLine(_ operands: ArraySlice<String>) -> Bool {
        let operands = Array(operands)
        return operands.count == 6 && operands[0] == "--from" && operands[3] == "--to"
            && [1, 2, 4, 5].allSatisfy { isCoordinate(operands[$0]) }
    }

    private static func isCoordinate(_ operand: String) -> Bool { Double(operand)?.isFinite == true }
}

extension CLI {
    /// Connects to the worker, starting it when needed, and returns 0, or the exit code for `e2e` when ssh cannot reach it.
    static func reachWorker(_ config: E2EConfig, interruption: Interruption) async throws -> Int32 {
        let task = Task {
            await WorkerStart.reachWorker(
                config, interruption: interruption, statusWriter: ExecCommand.defaultStatusWriter,
                connect: {
                    await result { try await ProcessRunner.runCapturingControl(SSHRsync.preflightArgs(config: config)).exitCode }
                },
                start: { command in await result { try await ProcessRunner.runEndingGroupOnCancelToStderr(command) } }
            )
        }
        interruption.whenReceived { task.cancel() }
        let connection = await task.value
        try interruption.check()
        let exitCode = try connection.result.get()
        if exitCode == SSHRsync.connectionFailed {
            ExecCommand.defaultStatusWriter("error: worker unreachable" + (connection.startFailure.map { ": \($0)" } ?? ""))
        }
        return exitCode
    }

    private static func result(_ run: () async throws -> Int32) async -> Result<Int32, any Error> {
        do { return .success(try await run()) } catch { return .failure(error) }
    }

    func parseUI(arguments: ArraySlice<String>) throws -> ParsedCommand {
        var args = arguments
        var options = ExecOptions()
        var jsonRefusals = false
        var session: String?
        while let flag = args.first {
            try RetiredName.refuseFlag(flag, in: .uiOptions)
            if flag == "--json-refusals" {
                jsonRefusals = true
                args = args.dropFirst()
                continue
            }
            guard ["--env-file", "-e", "--connect-timeout", "-t", "--session"].contains(flag) else { break }
            args = args.dropFirst()
            guard let value = args.popFirst(), !value.isEmpty, !value.hasPrefix("-") else {
                throw UsageError(message: "missing value for \(flag)")
            }
            switch flag {
            case "--session": session = value
            case "-e", "--env-file": options.envFile = value
            default:
                guard let timeout = Int(value).flatMap(WorkerConnection.ConnectTimeout.init) else {
                    throw UsageError(message: "invalid --connect-timeout '\(value)'")
                }
                options.connectTimeout = timeout
            }
        }

        let helpFlags = ["--help", "-h"]
        if args.first.map(helpFlags.contains) ?? true {
            return .subcommandHelp("""
                Use -e/--env-file PATH and -t/--connect-timeout SECONDS before the action.
                Use --json-refusals before the action to get exit 1 with refusal and actions on stdout
                when the test runner has ended or a receipt is missing.
                \(UIAction.allCases.map(\.synopsis).joined(separator: "\n"))

                Run e2e ui ACTION -h for action help. For scoped type, -h is literal text.

                Bare status discovers the active session. Save the ID from start.
                Replies carry request, the number of every request the driver received. Its receipt is what the
                driver wrote back for it; an error receipt means no input reached the app. Scoped status returns the
                last request, its receipt and outcome: answered, or unknown when it has no receipt.
                Inspect it after a disconnect before repeating input.
                Stop is a request that ends the session and brings its archive back. The app keeps running
                unless --quit is given. Abort ends the test runner without a request, for when stop cannot finish.

                \(UIAction.screenshotHelp)
                """)
        }
        let name = args.removeFirst()
        guard let action = UIAction(rawValue: name) else {
            throw UsageError(message: "unknown UI action or option '\(name)'")
        }
        // Text and launch arguments can contain literal help flags.
        if action != .type || session == nil, args.count == 1, let flag = args.first, helpFlags.contains(flag) {
            return .subcommandHelp(action.help)
        }
        if let session {
            guard action != .check, action != .start else {
                throw UsageError(message: "\(name) does not take --session")
            }
            guard session.range(of: #"^[0-9a-f]{32}\z"#, options: .regularExpression) != nil else {
                throw UsageError(message: "invalid session ID. Use the ID returned by start.")
            }
        } else if action != .check && action != .start && action != .status {
            throw UsageError(message: "expected a session ID. Use \(action.synopsis)")
        }

        let operands = Array(args)
        // A complete invocation can use --screenshot as its literal text or selector value.
        if try !action.accepts(operands) {
            guard action.supportsScreenshot, operands.last == "--screenshot",
                  try action.accepts(Array(operands.dropLast())) else {
                throw UsageError(message: "expected \(action.synopsis)")
            }
        }
        let prefix = session.map { ["--session", $0] } ?? []
        return .ui(UIInvocation(options: options, jsonRefusals: jsonRefusals, isInSession: session != nil,
                                startsWorker: action == .start, asksForSession: session == nil && (action == .check || action == .status),
                                actionArguments: prefix + [name] + operands))
    }
}
