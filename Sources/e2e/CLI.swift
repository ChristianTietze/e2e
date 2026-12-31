import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

struct CLI {
    /// BSD-style usage error exit code used by argument parsers.
    static let usageExitCode: Int32 = 2

    enum ParsedCommand {
        case ui(UIInvocation)
        case help
        case version
        case subcommandHelp(String)
        case exec(ExecInvocation)
        case initCommand
        case provision(ProvisionInvocation)
        case doctor(DoctorInvocation)
        case config(ConfigInvocation)
        case lock(LockInvocation)
        case changelog(ChangelogCommand.Action)
        case usage
    }

    struct LockInvocation {
        let options: DoctorOptions
        let action: LockCommand.Action
    }

    struct ExecOptions: Equatable {
        enum Mode {
            case ordinary, dryRun, json
        }

        var noClearOut: Bool = false
        var keepTmp: Bool = false
        var printCommand: Bool = false
        var mode: Mode = .ordinary
        var envFile: String?
        var connectTimeout: WorkerConnection.ConnectTimeout?
    }

    struct ExecInvocation {
        let options: ExecOptions
        let projectCommand: [String]
    }

    struct UIInvocation {
        let options: ExecOptions
        let jsonRefusals: Bool
        /// Whether the call names a session with `--session`.
        let isInSession: Bool
        /// The action and its operands, after `--session ID` for a call in a session.
        let actionArguments: [String]
    }

    struct ProvisionOptions: Equatable {
        var envFile: String?
        var connectTimeout: WorkerConnection.ConnectTimeout?
    }

    struct ProvisionInvocation {
        let options: ProvisionOptions
        let scriptPath: String
    }

    struct DoctorOptions: Equatable {
        var envFile: String?
        var connectTimeout: WorkerConnection.ConnectTimeout?
    }

    struct DoctorInvocation {
        let options: DoctorOptions
    }

    struct ConfigOptions: Equatable {
        var envFile: String?
    }

    enum ConfigSubcommand: Equatable {
        case read(keyName: String?)
        case setInteractive
        case setKeyValue(key: String, value: String)
    }

    struct ConfigInvocation {
        let options: ConfigOptions
        let subcommand: ConfigSubcommand
    }

    struct UsageError: Error, LocalizedError {
        let message: String

        var errorDescription: String? { message }
        var exitCode: Int32 { CLI.usageExitCode }
    }

    static let usageBanner = """
        usage: e2e <command>

        commands:
          ui <action>                      drive a macOS app on the worker
          init                             create the project's config files in e2e/
          doctor [options]                 verify the host, the worker and the connection
          config [<key>]                   print resolved configuration
          config set [KEY VALUE]           update the env file
          exec [options] -- <cmd...>       sync, execute, pull (optional --json result)
          provision --script <path>        run a setup script on the worker
          lock status|hold                 show or hold the worker's screen lock
          changelog [options]              print what changed since the project's E2E_VERSION
          usage                            print how to use this e2e, for agents and people
          version, --version               print the version of e2e

        options (common):
          -e, --env-file <path>            env file, dotenv syntax (default: e2e/local.env)
          -t, --connect-timeout <seconds>  seconds ssh may take to connect (default: 5)

        Run `e2e <command> -h` for command-specific usage or `e2e ui -h` for UI actions.
        after an upgrade, in each project: run `e2e changelog`, update the project's scripts and agent
        instructions, then run `e2e changelog --done`.
        """

    static let execUsage = """
        usage: e2e exec [options] -- <cmd...>

        Sync the host root to the worker, execute <cmd> there, pull worker out to host out.

        options:
          -v, --verbose, --print-command   print each shell command before running
          -n, --dry-run                    print commands without executing
          --json                           write one JSON result to stdout and stream logs to stderr
          --no-clear-out                   skip clearing worker out
          --keep-tmp                       keep the command's TMPDIR on the worker until the next run
          -e, --env-file <path>            env file, dotenv syntax (default: e2e/local.env)
          -t, --connect-timeout <seconds>  seconds ssh may take to connect (default: 5)

        With --json, read projectExitCode for the project command's status. e2e exits 0 when
        the status is confirmed and the run's other work succeeds. A busy worker exits 75.
        --json and --dry-run are mutually exclusive.
        """

    static let doctorUsage = """
        usage: e2e doctor [options]

        Verify host tools, the connection to the worker, and tools on the worker.

        options:
          -e, --env-file <path>            env file, dotenv syntax (default: e2e/local.env)
          -t, --connect-timeout <seconds>  seconds ssh may take to connect (default: 5)
        """

    static let configUsage = """
        usage: e2e config [options] [<key>]
               e2e config set [options] [KEY VALUE]

        Print resolved configuration (all keys or a single key).
        With 'set', update the env file interactively or by key/value.
        The env file overrides the project's e2e/project.env, and that the host's
        ~/.config/e2e/worker.env. Relative paths in all three resolve against the project
        directory, the nearest one from here upward in this Git checkout that has
        e2e/project.env.

        options:
          -e, --env-file <path>  env file, dotenv syntax (default: e2e/local.env)
        """

    static let lockUsage = """
        usage: e2e lock status [options]
               e2e lock hold [options] [--reason <text>] [-- <cmd...>]

        Every exec, provision and ui session holds the worker's screen while it runs,
        so they take turns. 'status' shows who holds the screen. 'hold' takes it from
        this host until <cmd> exits, or until Ctrl-C without one, so runs and sessions
        wait meanwhile; <cmd> runs on this host. Set E2E_LOCK_WAIT to wait for a held
        screen. A held screen exits 75.

        options:
          --reason <text>                  what the hold is for, shown by 'status'
          -e, --env-file <path>            env file, dotenv syntax (default: e2e/local.env)
          -t, --connect-timeout <seconds>  seconds ssh may take to connect (default: 5)
        """

    static let initUsage = """
        usage: e2e init

        Create the project's config in the current directory: e2e/project.env,
        e2e/excludes.rsync, and an e2e/.gitignore that covers e2e/local.env and
        e2e/history/. Existing files are kept; an existing e2e/.gitignore gets the
        lines it lacks.
        """

    static let changelogUsage = """
        usage: e2e changelog [--since <X.Y.Z>]
               e2e changelog --done

        Print the releases of e2e after the project's E2E_VERSION, oldest first, with
        what each one asks a project to change. Without an E2E_VERSION, print them all.

        options:
          --since <X.Y.Z>  print the releases after this one instead
          --done           set E2E_VERSION in e2e/project.env to the installed release;
                           run it once the project's scripts and agent instructions match
        """

    static let usageUsage = """
        usage: e2e usage

        Print how to use the installed e2e: running tests, driving the UI, where results are
        kept, sharing the screen and upgrading. In a project, also the path of its project.env.
        It does not connect to the worker.
        """

    static let provisionUsage = """
        usage: e2e provision [options] --script <path>

        Sync the host root and run a setup script on the worker.

        options:
          -s, --script <path>              path to provision script (required)
          -e, --env-file <path>            env file, dotenv syntax (default: e2e/local.env)
          -t, --connect-timeout <seconds>  seconds ssh may take to connect (default: 5)
        """

    func run(arguments: [String] = CommandLine.arguments) async -> Int32 {
        do {
            let command = try parse(arguments: arguments)
            switch command {
            case let .ui(invocation):
                let config = try loadConfig(for: invocation.options, showsNotices: !invocation.isInSession)
                let interruption = Interruption.install()
                if invocation.actionArguments.first == "start", let start = config.workerStart {
                    let exitCode = try await Self.reachWorker(config: config, start: start, interruption: interruption)
                    guard exitCode == 0 else { return exitCode }
                }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
                let resource = Bundle.module.resourceURL!.appendingPathComponent("UI/client.py")
                let sshArguments = SSHRsync.sshArgs(config: config, remoteCommand: "").dropLast()
                var clientArguments = [resource.path, config.historyDir.path] + sshArguments + ["--"]
                if invocation.jsonRefusals {
                    var recoveryOptions: [String] = []
                    if let envFile = invocation.options.envFile {
                        recoveryOptions += ["--env-file", envFile]
                    }
                    if let timeout = invocation.options.connectTimeout {
                        recoveryOptions += ["--connect-timeout", String(timeout.seconds)]
                    }
                    let encodedOptions = try JSONEncoder().encode(recoveryOptions)
                    clientArguments += ["--json-refusals", String(decoding: encodedOptions, as: UTF8.self)]
                }
                process.arguments = clientArguments + invocation.actionArguments
                try process.run()
                let client = process.processIdentifier
                interruption.whenReceived { killpg(client, interruption.signal ?? SIGTERM) }
                process.waitUntilExit()
                if process.terminationStatus == SSHRsync.connectionFailed, ["check", "status"].contains(invocation.actionArguments.first),
                   config.workerStart?.starts(config.ssh) == true {
                    fputs("[e2e] `e2e ui start` starts the worker\n", stderr)
                }
                return process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
            case .help:
                fputs(Self.usageBanner + "\n", stderr)
                return 0
            case .version:
                print(Version.current)
                return 0
            case let .subcommandHelp(text):
                fputs(text + "\n", stderr)
                return 0
            case let .exec(invocation):
                if invocation.options.mode == .json {
                    return try await runJSONExec(invocation)
                }
                let config = try RunConfig(loadConfig(for: invocation.options))
                if invocation.options.mode == .dryRun {
                    Self.dryRun(projectCommand: invocation.projectCommand, config: config, keepTmp: invocation.options.keepTmp)
                    return 0
                }
                return try await runOrdinaryExec(
                    invocation.projectCommand, config: config, clearWorkerOut: config.clearWorkerOut, keepTmp: invocation.options.keepTmp
                )
            case .initCommand:
                try InitCommand(directory: FileManager.default.currentDirectoryPath).run()
                return 0
            case let .provision(invocation):
                let config = try RunConfig(loadConfig(for: ExecOptions(
                    noClearOut: false,
                    printCommand: false,
                    envFile: invocation.options.envFile,
                    connectTimeout: invocation.options.connectTimeout
                )))
                let projectCommand = try provisionProjectCommand(scriptPath: invocation.scriptPath, hostRoot: config.hostRoot)
                return try await runOrdinaryExec(projectCommand, config: config, clearWorkerOut: false, keepTmp: false)
            case let .doctor(invocation):
                let config: E2EConfig
                do {
                    config = try loadConfig(for: ExecOptions(
                        noClearOut: false,
                        printCommand: false,
                        envFile: invocation.options.envFile,
                        connectTimeout: invocation.options.connectTimeout
                    ))
                } catch {
                    DoctorCommand.reportConfigLoadFailure(error)
                    return 1
                }
                return await DoctorCommand.run(config: config)
            case let .lock(invocation):
                let config = try loadConfig(for: ExecOptions(
                    envFile: invocation.options.envFile, connectTimeout: invocation.options.connectTimeout
                ))
                switch invocation.action {
                case .status:
                    return try await LockCommand.status(config: config)
                case let .hold(reason, command):
                    return try LockCommand.hold(config: config, reason: reason, command: command)
                }
            case let .changelog(action):
                let project = ProjectDirectory(containing: FileManager.default.currentDirectoryPath)
                try ChangelogCommand(project: project).run(action)
                return 0
            case .usage:
                let project = ProjectDirectory(containing: FileManager.default.currentDirectoryPath)
                try UsageCommand(project: project).run()
                return 0
            case let .config(invocation):
                switch invocation.subcommand {
                case let .read(keyName):
                    let sources = configSources(envFile: invocation.options.envFile)
                    let retiredKeys = sources.retiredKeys
                    let config: E2EConfig
                    do {
                        config = try ConfigLoader.resolve(sources)
                    } catch {
                        Self.reportConfigErrors(retiredKeys.map(\.hint) + error.remedies)
                        return 1
                    }
                    let exitCode = ConfigCommand.run(config: config, keyName: keyName, sources: sources)
                    Self.reportConfigErrors(retiredKeys.map(\.hint))
                    if let exitCode {
                        return retiredKeys.isEmpty ? exitCode : 1
                    }
                    if let retired = RetiredName.key(keyName!) {
                        throw UsageError(message: retired.renamed)
                    }
                    throw UsageError(message: "unknown config key '\(keyName!)'")
                case .setInteractive:
                    return ConfigSetCommand.run(key: nil, value: nil, envFile: envFile(invocation.options.envFile))
                case let .setKeyValue(key, value):
                    return ConfigSetCommand.run(key: key, value: value, envFile: envFile(invocation.options.envFile))
                }
            }
        } catch let error as UsageError {
            fputs("error: \(error.message)\n", stderr)
            if arguments.dropFirst().first == "ui" {
                fputs("Run `e2e ui --help` for usage.\n", stderr)
            } else {
                fputs(Self.usageBanner + "\n", stderr)
            }
            return error.exitCode
        } catch let error as ConfigLoaderError {
            Self.reportConfigErrors(error.remedies)
            return 1
        } catch let error as ExecCommand.PhaseFailure {
            fputs("error: \(error)\n", stderr)
            return error.exitCode
        } catch let error as RunHistory.SaveFailure {
            fputs("error: \(error)\n", stderr)
            return 1
        } catch let error as WorkerLock.Busy {
            fputs("error: \(error)\n", stderr)
            return WorkerLock.busyExitCode
        } catch let error as WorkerLock.Failure {
            fputs("error: \(error)\n", stderr)
            return error.exitCode
        } catch let error as Interrupted {
            fputs("error: \(error)\n", stderr)
            return error.exitCode
        } catch {
            fputs("error: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    func parse(arguments: [String]) throws -> ParsedCommand {
        // Expected shape mirrors swift-argument-parser style:
        // e2e exec -- <command...>
        let userArguments = Array(arguments.dropFirst())

        guard let command = userArguments.first else {
            return .help
        }

        switch command {
        case "--help", "-h", "help":
            return .help
        case "--version", "version":
            guard userArguments.count == 1 else {
                throw UsageError(message: "version does not accept arguments")
            }
            return .version
        case "ui":
            return try parseUI(arguments: userArguments.dropFirst())
        case "exec":
            let rest = Array(userArguments.dropFirst())
            let beforeSeparator = rest.firstIndex(of: "--").map { Array(rest[..<$0]) } ?? rest
            if beforeSeparator.contains("--help") || beforeSeparator.contains("-h") {
                return .subcommandHelp(Self.execUsage)
            }
            let invocation = try parseExecInvocation(arguments: rest)
            return .exec(invocation)
        case "init":
            let rest = userArguments.dropFirst()
            if rest.contains("--help") || rest.contains("-h") {
                return .subcommandHelp(Self.initUsage)
            }
            guard rest.isEmpty else {
                throw UsageError(message: "init does not accept positional arguments")
            }
            return .initCommand
        case "provision":
            let rest = Array(userArguments.dropFirst())
            if rest.contains("--help") || rest.contains("-h") {
                return .subcommandHelp(Self.provisionUsage)
            }
            let invocation = try parseProvisionInvocation(arguments: rest)
            return .provision(invocation)
        case "doctor":
            let rest = Array(userArguments.dropFirst())
            if rest.contains("--help") || rest.contains("-h") {
                return .subcommandHelp(Self.doctorUsage)
            }
            let invocation = try parseDoctorInvocation(arguments: rest)
            return .doctor(invocation)
        case "config":
            let rest = Array(userArguments.dropFirst())
            if rest.contains("--help") || rest.contains("-h") {
                return .subcommandHelp(Self.configUsage)
            }
            let invocation = try parseConfigInvocation(arguments: rest)
            return .config(invocation)
        case "lock":
            let rest = Array(userArguments.dropFirst())
            let beforeSeparator = rest.firstIndex(of: "--").map { Array(rest[..<$0]) } ?? rest
            if beforeSeparator.contains("--help") || beforeSeparator.contains("-h") {
                return .subcommandHelp(Self.lockUsage)
            }
            return .lock(try parseLockInvocation(arguments: rest))
        case "changelog":
            let rest = Array(userArguments.dropFirst())
            if rest.contains("--help") || rest.contains("-h") {
                return .subcommandHelp(Self.changelogUsage)
            }
            return .changelog(try parseChangelogAction(arguments: rest))
        case "usage":
            let rest = userArguments.dropFirst()
            if rest.contains("--help") || rest.contains("-h") {
                return .subcommandHelp(Self.usageUsage)
            }
            guard rest.isEmpty else {
                throw UsageError(message: "usage does not accept arguments")
            }
            return .usage
        default:
            throw UsageError(message: "unknown command '\(command)'")
        }
    }

    func parseExecInvocation(arguments: [String]) throws -> ExecInvocation {
        guard let separatorIndex = arguments.firstIndex(of: "--") else {
            throw UsageError(message: "missing '--' separator before the project command")
        }

        let options = try parseExecOptions(arguments: Array(arguments[..<separatorIndex]))
        let projectCommand = Array(arguments[(separatorIndex + 1)...])
        guard !projectCommand.isEmpty else {
            throw UsageError(message: "missing project command after '--'")
        }

        return ExecInvocation(options: options, projectCommand: projectCommand)
    }

    private func parseExecOptions(arguments: [String]) throws -> ExecOptions {
        var options = ExecOptions()
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--no-clear-out":
                options.noClearOut = true
                index += 1
            case "--keep-tmp":
                options.keepTmp = true
                index += 1
            case "--verbose", "-v", "-p", "--print-command":
                options.printCommand = true
                index += 1
            case "--dry-run", "-n", "--json":
                let mode: ExecOptions.Mode = arg == "--json" ? .json : .dryRun
                guard options.mode == .ordinary || options.mode == mode else {
                    throw UsageError(message: "--json and --dry-run cannot be combined")
                }
                options.mode = mode
                index += 1
            case "--env-file", "-e":
                guard index + 1 < arguments.count else {
                    throw UsageError(message: "missing value for --env-file")
                }
                options.envFile = arguments[index + 1]
                index += 2
            case "--connect-timeout", "-t":
                options.connectTimeout = try connectTimeout(arguments, at: index + 1)
                index += 2
            default:
                try RetiredName.refuseFlag(arg, in: .exec)
                throw UsageError(message: "unknown exec option '\(arg)'")
            }
        }

        return options
    }

    private func parseProvisionInvocation(arguments: [String]) throws -> ProvisionInvocation {
        var options = ProvisionOptions()
        var scriptPath: String?
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--script", "-s":
                guard index + 1 < arguments.count else {
                    throw UsageError(message: "missing value for --script")
                }
                scriptPath = arguments[index + 1]
                index += 2
            case "--env-file", "-e":
                guard index + 1 < arguments.count else {
                    throw UsageError(message: "missing value for --env-file")
                }
                options.envFile = arguments[index + 1]
                index += 2
            case "--connect-timeout", "-t":
                options.connectTimeout = try connectTimeout(arguments, at: index + 1)
                index += 2
            default:
                try RetiredName.refuseFlag(arg, in: .provision)
                throw UsageError(message: "unknown provision option '\(arg)'")
            }
        }

        guard let scriptPath, !scriptPath.isEmpty else {
            throw UsageError(message: "missing required --script <path>")
        }
        return ProvisionInvocation(options: options, scriptPath: scriptPath)
    }

    private func parseDoctorInvocation(arguments: [String]) throws -> DoctorInvocation {
        var options = DoctorOptions()
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--env-file", "-e":
                guard index + 1 < arguments.count else {
                    throw UsageError(message: "missing value for --env-file")
                }
                options.envFile = arguments[index + 1]
                index += 2
            case "--connect-timeout", "-t":
                options.connectTimeout = try connectTimeout(arguments, at: index + 1)
                index += 2
            default:
                try RetiredName.refuseFlag(arg, in: .doctor)
                if arg.hasPrefix("-") {
                    throw UsageError(message: "unknown doctor option '\(arg)'")
                }
                throw UsageError(message: "doctor does not accept positional arguments")
            }
        }
        return DoctorInvocation(options: options)
    }

    private func parseLockInvocation(arguments: [String]) throws -> LockInvocation {
        guard let subcommand = arguments.first, ["status", "hold"].contains(subcommand) else {
            throw UsageError(message: "lock expects 'status' or 'hold'")
        }
        let separator = arguments.firstIndex(of: "--")
        let options = Array(arguments[1..<(separator ?? arguments.count)])
        let command = separator.map { Array(arguments[($0 + 1)...]) } ?? []
        var parsed = DoctorOptions()
        var reason: String?
        var index = 0
        while index < options.count {
            switch options[index] {
            case "--env-file", "-e":
                guard index + 1 < options.count else {
                    throw UsageError(message: "missing value for --env-file")
                }
                parsed.envFile = options[index + 1]
            case "--connect-timeout", "-t":
                parsed.connectTimeout = try connectTimeout(options, at: index + 1)
            case "--reason" where subcommand == "hold":
                guard index + 1 < options.count else {
                    throw UsageError(message: "missing value for --reason")
                }
                let text = options[index + 1]
                guard !text.isEmpty, !text.contains(where: \.isNewline) else {
                    throw UsageError(message: "--reason must be one nonempty line")
                }
                reason = text
            default:
                throw UsageError(message: "unknown lock \(subcommand) option '\(options[index])'")
            }
            index += 2
        }
        if subcommand == "status" {
            guard separator == nil else {
                throw UsageError(message: "lock status does not run a command")
            }
            return LockInvocation(options: parsed, action: .status)
        }
        if separator != nil && command.isEmpty {
            throw UsageError(message: "missing command after '--'")
        }
        return LockInvocation(options: parsed, action: .hold(reason: reason, command: command))
    }

    private func parseChangelogAction(arguments: [String]) throws -> ChangelogCommand.Action {
        var since: Version?
        var isDone = false
        var index = 0
        while index < arguments.count {
            switch arguments[index] {
            case "--since":
                guard index + 1 < arguments.count else {
                    throw UsageError(message: "missing value for --since")
                }
                guard let version = Version(arguments[index + 1]) else {
                    throw UsageError(message: "invalid --since '\(arguments[index + 1])'; expected a release such as \(Version.current)")
                }
                since = version
                index += 2
            case "--done":
                isDone = true
                index += 1
            default:
                throw UsageError(message: "unknown changelog option '\(arguments[index])'")
            }
        }
        guard !isDone || since == nil else {
            throw UsageError(message: "--since and --done cannot be combined")
        }
        return isDone ? .done : .show(since: since)
    }

    /// The `--connect-timeout` value at `index`.
    private func connectTimeout(_ arguments: [String], at index: Int) throws -> WorkerConnection.ConnectTimeout {
        guard index < arguments.count else {
            throw UsageError(message: "missing value for --connect-timeout")
        }
        guard let timeout = Int(arguments[index]).flatMap(WorkerConnection.ConnectTimeout.init) else {
            throw UsageError(message: "invalid --connect-timeout '\(arguments[index])'")
        }
        return timeout
    }

    func parseConfigInvocation(arguments: [String]) throws -> ConfigInvocation {
        if arguments.first == "set" {
            return try parseConfigSetInvocation(arguments: Array(arguments.dropFirst()))
        }

        var options = ConfigOptions()
        var keyName: String?
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--env-file", "-e":
                guard index + 1 < arguments.count else {
                    throw UsageError(message: "missing value for --env-file")
                }
                options.envFile = arguments[index + 1]
                index += 2
            default:
                if arg.hasPrefix("-") {
                    throw UsageError(message: "unknown config option '\(arg)'")
                }
                guard keyName == nil else {
                    throw UsageError(message: "config accepts at most one positional argument")
                }
                keyName = arg
                index += 1
            }
        }
        return ConfigInvocation(options: options, subcommand: .read(keyName: keyName))
    }

    private func parseConfigSetInvocation(arguments: [String]) throws -> ConfigInvocation {
        var options = ConfigOptions()
        var key: String?
        var value: String?
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--env-file", "-e":
                guard index + 1 < arguments.count else {
                    throw UsageError(message: "missing value for --env-file")
                }
                options.envFile = arguments[index + 1]
                index += 2
            default:
                let takesOptions = key.flatMap(ConfigKey.init(rawValue:))?.valueKind == .words && value == nil
                if arg.hasPrefix("-"), !takesOptions {
                    throw UsageError(message: "unknown config set option '\(arg)'")
                }
                if key == nil {
                    key = arg
                } else if value == nil {
                    value = arg
                } else {
                    throw UsageError(message: "config set accepts at most two positional arguments")
                }
                index += 1
            }
        }
        if key != nil && value == nil {
            throw UsageError(message: "config set requires both KEY and VALUE")
        }
        if let key, let value {
            return ConfigInvocation(options: options, subcommand: .setKeyValue(key: key, value: value))
        }
        return ConfigInvocation(options: options, subcommand: .setInteractive)
    }

    /// `path`, else the env file the project uses, printing the notices about `.e2e.env` unless told not to.
    private func envFile(_ path: String?, showsNotices: Bool = true) -> String {
        if let path {
            return path
        }
        let (path, notices) = ProjectDirectory(containing: FileManager.default.currentDirectoryPath).defaultEnvFile()
        for notice in notices where showsNotices {
            fputs("[e2e] \(notice)\n", stderr)
        }
        return path
    }

    /// The sources for the current directory, printing a notice when the project's usages are at another release than this one,
    /// and those about `.e2e.env`, unless told not to.
    private func configSources(envFile: String?, showsNotices: Bool = true) -> ConfigSources {
        let sources = ConfigSources.read(
            environment: ProcessInfo.processInfo.environment,
            envFilePath: self.envFile(envFile, showsNotices: showsNotices),
            requiresEnvFile: envFile != nil,
            workingDirectory: FileManager.default.currentDirectoryPath
        )
        // An invalid version or unreadable project file gets no notice, because loading reports it as an error.
        if showsNotices, let projectFile = sources.projectFile, case let .success(usages) = Result(catching: projectFile.usagesVersion),
           let notice = ChangelogCommand.notice(forUsagesAt: usages) {
            fputs("[e2e] \(notice)\n", stderr)
        }
        return sources
    }

    private func loadConfig(for options: ExecOptions, showsNotices: Bool = true) throws -> E2EConfig {
        let baseConfig = try ConfigLoader.load(configSources(envFile: options.envFile, showsNotices: showsNotices))
        let config = applyingExecOverrides(options, to: baseConfig)
        guard FileManager.default.fileExists(atPath: config.hostRoot.path) else {
            throw UsageError(message: "E2E_HOST_ROOT does not exist: \(config.hostRoot.path)")
        }
        return config
    }

    func applyingExecOverrides(_ options: ExecOptions, to baseConfig: E2EConfig) -> E2EConfig {
        return E2EConfig(
            project: baseConfig.project,
            ssh: WorkerConnection(
                user: baseConfig.ssh.user,
                hostname: baseConfig.ssh.hostname,
                port: baseConfig.ssh.port,
                connectTimeout: options.connectTimeout ?? baseConfig.ssh.connectTimeout
            ),
            sshOpts: baseConfig.sshOpts,
            workerStart: baseConfig.workerStart,
            hostRoot: baseConfig.hostRoot,
            workerRoot: baseConfig.workerRoot,
            emptyValueHidingWorkerRoot: baseConfig.emptyValueHidingWorkerRoot,
            workerOut: baseConfig.workerOut,
            lockWait: baseConfig.lockWait,
            hostOut: baseConfig.hostOut,
            historyDir: baseConfig.historyDir,
            rsyncOpts: baseConfig.rsyncOpts,
            rsyncExcludes: baseConfig.rsyncExcludes,
            rsyncExcludeFile: baseConfig.rsyncExcludeFile,
            clearWorkerOut: options.noClearOut ? false : baseConfig.clearWorkerOut,
            printCommand: options.printCommand ? true : baseConfig.printCommand,
            traceFile: baseConfig.traceFile,
            version: baseConfig.version
        )
    }

    static func dryRun(
        projectCommand: [String],
        config: RunConfig,
        runID: String = RunHistory.newRunID(),
        keepTmp: Bool = false,
        writer: (String) -> Void = { fputs($0 + "\n", stderr) }
    ) {
        writer("[e2e] dry run: nothing executed. These commands would run, in order:")
        writer("[preflight] \(ShellWords(SSHRsync.preflightArgs(config: config.base)).line)")
        writer("[lock] \(ShellWords(WorkerLock.args(config: config.base, claim: .run(config.workerRoot), holder: WorkerLock.holderLine(startedAt: Date()))).line)")
        writer("[sync] \(ShellWords(SSHRsync.syncArgs(config: config)).line)")
        if config.clearWorkerOut {
            writer("[clear] \(ShellWords(SSHRsync.clearArgs(config: config)).line)")
        }
        writer("[execute] \(ShellWords(SSHRsync.executeArgs(config: config, projectCommand: projectCommand, runID: runID, keepTmp: keepTmp)).line)")
        writer("[pull] \(ShellWords(SSHRsync.pullArgs(config: config)).line)")
    }

    /// Prints each remedy on one line, with the line breaks a config value may hold escaped.
    private static func reportConfigErrors(_ remedies: [String]) {
        for remedy in remedies {
            let line = remedy.replacingOccurrences(of: "\r", with: "\\r").replacingOccurrences(of: "\n", with: "\\n")
            fputs("error: config: \(line)\n", stderr)
        }
    }

    private func runJSONExec(_ invocation: ExecInvocation) async throws -> Int32 {
        try await Self.runInterruptibly { interruption in
            let config: RunConfig
            do {
                config = try RunConfig(loadConfig(for: invocation.options))
            } catch {
                let remedies = (error as? ConfigLoaderError)?.remedies ?? []
                Self.reportConfigErrors(remedies)
                let message = remedies.isEmpty ? error.localizedDescription : remedies.joined(separator: "\n")
                let summary = ExecJSONResult(configFailure: message, signal: interruption.signal)
                if let failure = summary.error, remedies.isEmpty || failure.code == .interrupted {
                    fputs("error: \(failure.message)\n", stderr)
                }
                return try summary.write()
            }

            let runID = RunHistory.newRunID()
            let traceSink = makeTraceSink(config: config.base, reservingStandardOutput: true)
            let result = await ExecCommand.run(
                invocation.projectCommand,
                config: config,
                clearWorkerOut: config.clearWorkerOut,
                runID: runID,
                keepTmp: invocation.options.keepTmp,
                runner: ProcessRunner.runInOwnProcessGroupToStderr,
                execute: SSHRsync.confirmedExecute(
                    config: config, projectCommand: invocation.projectCommand, runID: runID, keepTmp: invocation.options.keepTmp
                ),
                lock: lock(config: config),
                history: RunHistory(config: config.base),
                interruption: interruption,
                traceSink: traceSink
            )
            let summary = ExecJSONResult(run: result, signal: interruption.signal)
            ExecCommand.reportCompletion(
                of: result, exitCode: summary.exitCode, traceSink: traceSink, statusWriter: ExecCommand.defaultStatusWriter
            )
            if let warning = summary.historyWarning {
                ExecCommand.defaultStatusWriter("[e2e] \(warning)")
            }
            if let failure = summary.error {
                fputs("error: \(failure.message)\n", stderr)
            }
            return try summary.write()
        }
    }

    private func runOrdinaryExec(
        _ projectCommand: [String], config: RunConfig, clearWorkerOut: Bool, keepTmp: Bool
    ) async throws -> Int32 {
        let traceSink = makeTraceSink(config: config.base)
        let lock = lock(config: config)
        return try await Self.runInterruptibly { interruption in
            var reportedExitCode: Int32?
            let result = await ExecCommand.run(
                projectCommand,
                config: config,
                clearWorkerOut: clearWorkerOut,
                keepTmp: keepTmp,
                lock: lock,
                history: RunHistory(config: config.base),
                interruption: interruption,
                traceSink: traceSink,
                beforeUnlock: { result in
                    let completion = Self.ordinaryCompletion(result)
                    if let warning = completion.historyWarning {
                        ExecCommand.defaultStatusWriter("[e2e] \(warning)")
                    }
                    if case let .success(code) = completion.exit {
                        ExecCommand.reportCompletion(
                            of: result, exitCode: code, traceSink: traceSink, statusWriter: ExecCommand.defaultStatusWriter
                        )
                        reportedExitCode = code
                    }
                }
            )
            if let reportedExitCode { return reportedExitCode }
            return try Self.finishOrdinaryExec(result, interruption: interruption, traceSink: traceSink)
        }
    }

    static func finishOrdinaryExec(
        _ result: ExecCommand.RunResult,
        interruption: Interruption,
        traceSink: any TraceSink,
        statusWriter: ExecCommand.StatusWriter = ExecCommand.defaultStatusWriter
    ) throws -> Int32 {
        var exit = ordinaryCompletion(result).exit
        if let interrupted = result.interruption {
            exit = .failure(interrupted)
        } else if case .failure = exit, let signal = interruption.signal {
            exit = .failure(Interrupted(signal: signal))
        }
        let exitCode: Int32 = switch exit {
        case let .success(code): code
        case let .failure(failure as ExecCommand.PhaseFailure): failure.exitCode
        case .failure(is WorkerLock.Busy): WorkerLock.busyExitCode
        case let .failure(failure as WorkerLock.Failure): failure.exitCode
        case let .failure(interrupted as Interrupted): interrupted.exitCode
        default: 1
        }
        ExecCommand.reportCompletion(of: result, exitCode: exitCode, traceSink: traceSink, statusWriter: statusWriter)
        return try exit.get()
    }

    private static func ordinaryCompletion(
        _ result: ExecCommand.RunResult
    ) -> (exit: Result<Int32, any Error>, historyWarning: RunHistory.SaveFailure?) {
        let phaseError = result.phases.lazy.compactMap { phase -> (any Error)? in
            if phase.phase == .pull && result.projectExitCode != 0 { return nil }
            guard case let .failed(error) = phase.outcome else { return nil }
            return error
        }.first
        let error = result.lockError ?? phaseError
        let exit: Result<Int32, any Error> = error.map { .failure($0) } ?? .success(result.projectExitCode ?? 1)
        if case let .failed(historyError) = result.history {
            if error == nil && result.projectExitCode == 0 {
                return (.failure(historyError), nil)
            }
            return (exit, historyError)
        }
        return (exit, nil)
    }

    /// Connects to the worker and runs its start command when ssh cannot; returns 0 when the worker is ready, else the exit code for `e2e`.
    private static func reachWorker(config: E2EConfig, start: WorkerStart, interruption: Interruption) async throws -> Int32 {
        let task = Task { () async throws -> Int32 in
            let runner = ProcessRunner.runInOwnProcessGroupToStderr
            let connected = try await runner(SSHRsync.sshArgs(config: config, remoteCommand: "true"))
            guard connected == SSHRsync.connectionFailed, interruption.signal == nil else { return connected }
            let isReady = await start.run(
                for: config.ssh, interruption: interruption, statusWriter: ExecCommand.defaultStatusWriter, runner: runner
            )
            return isReady ? 0 : connected
        }
        interruption.whenReceived { task.cancel() }
        let result = await task.result
        try interruption.check()
        return try result.get()
    }

    /// Runs `run` with SIGINT and SIGTERM taken over: the first one cancels the task that runs it.
    private static func runInterruptibly(_ run: sending @escaping (Interruption) async throws -> Int32) async throws -> Int32 {
        let interruption = Interruption.install()
        let task = Task { try await run(interruption) }
        interruption.whenReceived { task.cancel() }
        return try await task.value
    }

    /// Takes the worker root's lock for a run started now, printing the command first when asked to.
    /// Reports a wait for a held lock, and how long it took, on stderr.
    private func lock(config: RunConfig) -> (Interruption) throws -> WorkerLock.Holder {
        let liveness = WorkerLock.Liveness.current
        let command = WorkerLock.args(
            config: config.base, claim: .run(config.workerRoot), holder: WorkerLock.holderLine(startedAt: Date()), liveness: liveness
        )
        return { interruption in
            if config.printCommand {
                fputs("[e2e] $ \(ShellWords(command).line)\n", stderr)
            }
            var waitStartedAt: Date?
            let holder = try WorkerLock.acquire(command, liveness: liveness, interruption: interruption) { busy in
                waitStartedAt = Date()
                fputs("[e2e] \(busy.waiting(seconds: config.lockWait.seconds))\n", stderr)
            }
            if let waitStartedAt {
                fputs("[e2e] lock taken after waiting \(Int(Date().timeIntervalSince(waitStartedAt).rounded()))s\n", stderr)
            } else {
                fputs("[e2e] lock taken\n", stderr)
            }
            return holder
        }
    }

    private func makeTraceSink(config: E2EConfig, reservingStandardOutput: Bool = false) -> any TraceSink {
        guard let traceFile = config.traceFile else {
            return NoopTraceSink()
        }
        if reservingStandardOutput, Self.pointsToStandardOutput(traceFile.path) {
            ExecCommand.defaultStatusWriter("[e2e] skipping trace because E2E_TRACE_FILE points to stdout")
            return NoopTraceSink()
        }
        return JSONLFileTraceSink(path: traceFile.path)
    }

    private static func pointsToStandardOutput(_ path: String) -> Bool {
        var output = stat()
        guard fstat(STDOUT_FILENO, &output) == 0 else { return false }

        var trace = stat()
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let descriptorPrefix = "/dev/fd/"
        let status: Int32
        if resolved.hasPrefix(descriptorPrefix), let descriptor = Int32(resolved.dropFirst(descriptorPrefix.count)) {
            // On macOS, stat on /dev/fd reports the descriptor filesystem's device number.
            status = fstat(descriptor, &trace)
        } else {
            status = stat(path, &trace)
        }
        return status == 0 && trace.st_dev == output.st_dev && trace.st_ino == output.st_ino
    }

    func provisionProjectCommand(
        scriptPath: String,
        hostRoot: HostPath,
        currentDirectory: String = FileManager.default.currentDirectoryPath
    ) throws -> [String] {
        let script = HostPath(scriptPath, relativeTo: currentDirectory)
        guard FileManager.default.fileExists(atPath: script.path) else {
            throw UsageError(message: "provision script does not exist: \(script.path)")
        }
        guard let relativePath = script.relativePath(in: hostRoot) else {
            throw UsageError(message: "provision script must be inside E2E_HOST_ROOT")
        }
        return ["bash", relativePath]
    }
}
