import Foundation

struct CLI {
    /// BSD-style usage error exit code used by argument parsers.
    static let usageExitCode: Int32 = 2

    enum ParsedCommand {
        case ui([String])
        case help
        case subcommandHelp(String)
        case exec(ExecInvocation)
        case initCommand
        case provision(ProvisionInvocation)
        case doctor(DoctorInvocation)
        case config(ConfigInvocation)
    }

    struct ExecOptions: Equatable {
        var noClearOut: Bool = false
        var printCommand: Bool = false
        var dryRun: Bool = false
        var envFile: String?
        var timeoutSSH: Int?
    }

    struct ExecInvocation {
        let options: ExecOptions
        let guestCommand: [String]
    }

    struct ProvisionOptions: Equatable {
        var envFile: String?
        var timeoutSSH: Int?
    }

    struct ProvisionInvocation {
        let options: ProvisionOptions
        let scriptPath: String
    }

    struct DoctorOptions: Equatable {
        var envFile: String?
        var timeoutSSH: Int?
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
          ui <action>                 drive a guest macOS application
          init                        scaffold .e2e.env and e2e/excludes.rsync
          doctor [options]            verify host, guest, and connectivity
          config [<key>]              print resolved configuration
          config set [KEY VALUE]      update dotenv file
          exec [options] -- <cmd...>  sync, run, pull artifacts
          provision --script <path>   run a guest setup script

        options (common):
          -e, --env-file <path>       dotenv file (default: .e2e.env)
          -t, --timeout-ssh <seconds> SSH timeout (default: 5)

        Run `e2e <command> --help` for command-specific usage.
        """

    static let execUsage = """
        usage: e2e exec [options] -- <cmd...>

        Sync local tree to guest, run <cmd> on guest, pull artifacts back.

        options:
          -v, --verbose, --print-command  print each shell command before running
          -n, --dry-run                   print commands without executing
          --no-clear-out                  skip clearing guest output directory
          -e, --env-file <path>           dotenv file (default: .e2e.env)
          -t, --timeout-ssh <seconds>     SSH timeout (default: 5)
        """

    static let doctorUsage = """
        usage: e2e doctor [options]

        Verify host tools, guest connectivity, and remote environment.

        options:
          -e, --env-file <path>        dotenv file (default: .e2e.env)
          -t, --timeout-ssh <seconds>  SSH timeout (default: 5)
        """

    static let configUsage = """
        usage: e2e config [options] [<key>]
               e2e config set [options] [KEY VALUE]

        Print resolved configuration (all keys or a single key).
        With 'set', update the dotenv file interactively or by key/value.

        options:
          -e, --env-file <path>        dotenv file (default: .e2e.env)
        """

    static let provisionUsage = """
        usage: e2e provision [options] --script <path>

        Sync tree and run a setup script on the guest.

        options:
          -s, --script <path>          path to provision script (required)
          -e, --env-file <path>        dotenv file (default: .e2e.env)
          -t, --timeout-ssh <seconds>  SSH timeout (default: 5)
        """

    func run(arguments: [String] = CommandLine.arguments) async -> Int32 {
        do {
            let command = try parse(arguments: arguments)
            switch command {
            case let .ui(arguments):
                var args = arguments
                var options = ExecOptions()
                if args.first == "--env-file" {
                    guard args.count >= 3 else { throw UsageError(message: "expected --env-file PATH ACTION") }
                    options.envFile = args[1]
                    args.removeFirst(2)
                }
                let config = try loadConfig(for: options)
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
                let resource = Bundle.module.resourceURL!.appendingPathComponent("UI/client.py")
                process.arguments = [resource.path, config.hostOut] + Array(SSHRsync.sshArgs(config: config, remoteCommand: "").dropLast()) + ["--"] + args
                try process.run()
                process.waitUntilExit()
                return process.terminationStatus
            case .help:
                fputs(Self.usageBanner + "\n", stderr)
                return 0
            case let .subcommandHelp(text):
                fputs(text + "\n", stderr)
                return 0
            case let .exec(invocation):
                let config = try loadConfig(for: invocation.options)
                if invocation.options.dryRun {
                    Self.dryRun(guestCommand: invocation.guestCommand, config: config)
                    return 0
                }
                let traceSink = makeTraceSink(config: config)
                return try await ExecCommand.run(
                    invocation.guestCommand,
                    config: config,
                    clearGuestOut: config.clearGuestOut,
                    traceSink: traceSink
                )
            case .initCommand:
                try runInit()
                return 0
            case let .provision(invocation):
                let config = try loadConfig(for: ExecOptions(
                    noClearOut: false,
                    printCommand: false,
                    envFile: invocation.options.envFile,
                    timeoutSSH: invocation.options.timeoutSSH
                ))
                let traceSink = makeTraceSink(config: config)
                let guestCommand = try provisionGuestCommand(scriptPath: invocation.scriptPath, hostRoot: config.hostRoot)
                return try await ExecCommand.run(
                    guestCommand,
                    config: config,
                    clearGuestOut: false,
                    traceSink: traceSink
                )
            case let .doctor(invocation):
                let config: E2EConfig
                do {
                    config = try loadConfig(for: ExecOptions(
                        noClearOut: false,
                        printCommand: false,
                        envFile: invocation.options.envFile,
                        timeoutSSH: invocation.options.timeoutSSH
                    ))
                } catch {
                    DoctorCommand.reportConfigLoadFailure(error)
                    return 1
                }
                return await DoctorCommand.run(config: config)
            case let .config(invocation):
                switch invocation.subcommand {
                case let .read(keyName):
                    let config: E2EConfig
                    let sources: ConfigSources
                    do {
                        if let envFile = invocation.options.envFile {
                            (config, sources) = try ConfigLoader.loadWithSources(
                                from: ProcessInfo.processInfo.environment,
                                dotenvPath: envFile
                            )
                        } else {
                            (config, sources) = try ConfigLoader.loadWithSources()
                        }
                    } catch {
                        DoctorCommand.reportConfigLoadFailure(error)
                        return 1
                    }
                    if let exitCode = ConfigCommand.run(config: config, keyName: keyName, sources: sources) {
                        return exitCode
                    }
                    throw UsageError(message: "unknown config key '\(keyName!)'")
                case .setInteractive:
                    let envFile = invocation.options.envFile ?? ".e2e.env"
                    return ConfigSetCommand.run(key: nil, value: nil, envFile: envFile)
                case let .setKeyValue(key, value):
                    let envFile = invocation.options.envFile ?? ".e2e.env"
                    return ConfigSetCommand.run(key: key, value: value, envFile: envFile)
                }
            }
        } catch let error as UsageError {
            fputs("error: \(error.message)\n", stderr)
            fputs(Self.usageBanner + "\n", stderr)
            return error.exitCode
        } catch let error as ConfigLoaderError {
            DoctorCommand.reportConfigLoadFailure(error)
            return 1
        } catch let error as ExecCommand.PhaseFailure {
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
        case "ui":
            let args = Array(userArguments.dropFirst())
            if args.isEmpty || args.first == "--help" || args.first == "-h" {
                return .subcommandHelp("""
                    e2e ui [--env-file PATH] check
                    e2e ui [--env-file PATH] start (--bundle-id ID | --app GUEST_PATH) [--idle SECONDS] [-- ARGS...]
                    e2e ui [--env-file PATH] status
                    e2e ui [--env-file PATH] --session ID ACTION

                    Session actions:
                      status | observe | click (--id ID | --label LABEL | --point X Y)
                      read (--id ID | --label LABEL) | type TEXT | key CHORD | relaunch | stop | abort

                    Use the ID from start. Bare status discovers the active session ID.
                    """)
            }
            return .ui(args)
        case "exec":
            let rest = Array(userArguments.dropFirst())
            let beforeSeparator = rest.firstIndex(of: "--").map { Array(rest[..<$0]) } ?? rest
            if beforeSeparator.contains("--help") || beforeSeparator.contains("-h") {
                return .subcommandHelp(Self.execUsage)
            }
            let invocation = try parseExecInvocation(arguments: rest)
            return .exec(invocation)
        case "init":
            guard userArguments.count == 1 else {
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
        default:
            throw UsageError(message: "unknown command '\(command)'")
        }
    }

    func parseExecInvocation(arguments: [String]) throws -> ExecInvocation {
        guard let separatorIndex = arguments.firstIndex(of: "--") else {
            throw UsageError(message: "missing '--' separator before guest command")
        }

        let options = try parseExecOptions(arguments: Array(arguments[..<separatorIndex]))
        let guestCommand = Array(arguments[(separatorIndex + 1)...])
        guard !guestCommand.isEmpty else {
            throw UsageError(message: "missing guest command after '--'")
        }

        return ExecInvocation(options: options, guestCommand: guestCommand)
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
            case "--verbose", "-v", "-p", "--print-command":
                options.printCommand = true
                index += 1
            case "--dry-run", "-n":
                options.dryRun = true
                index += 1
            case "--env-file", "-e":
                guard index + 1 < arguments.count else {
                    throw UsageError(message: "missing value for --env-file")
                }
                options.envFile = arguments[index + 1]
                index += 2
            case "--timeout-ssh", "-t":
                guard index + 1 < arguments.count else {
                    throw UsageError(message: "missing value for --timeout-ssh")
                }
                let rawValue = arguments[index + 1]
                guard let seconds = Int(rawValue), seconds > 0 else {
                    throw UsageError(message: "invalid --timeout-ssh '\(rawValue)'")
                }
                options.timeoutSSH = seconds
                index += 2
            default:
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
            case "--timeout-ssh", "-t":
                guard index + 1 < arguments.count else {
                    throw UsageError(message: "missing value for --timeout-ssh")
                }
                let rawValue = arguments[index + 1]
                guard let seconds = Int(rawValue), seconds > 0 else {
                    throw UsageError(message: "invalid --timeout-ssh '\(rawValue)'")
                }
                options.timeoutSSH = seconds
                index += 2
            default:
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
            case "--timeout-ssh", "-t":
                guard index + 1 < arguments.count else {
                    throw UsageError(message: "missing value for --timeout-ssh")
                }
                let rawValue = arguments[index + 1]
                guard let seconds = Int(rawValue), seconds > 0 else {
                    throw UsageError(message: "invalid --timeout-ssh '\(rawValue)'")
                }
                options.timeoutSSH = seconds
                index += 2
            default:
                if arg.hasPrefix("-") {
                    throw UsageError(message: "unknown doctor option '\(arg)'")
                }
                throw UsageError(message: "doctor does not accept positional arguments")
            }
        }
        return DoctorInvocation(options: options)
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
                if arg.hasPrefix("-") {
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

    private func loadConfig(for options: ExecOptions) throws -> E2EConfig {
        let baseConfig: E2EConfig
        if let envFile = options.envFile {
            baseConfig = try ConfigLoader.load(
                from: ProcessInfo.processInfo.environment,
                dotenvPath: envFile
            )
        } else {
            baseConfig = try ConfigLoader.load()
        }

        let config = applyingExecOverrides(options, to: baseConfig)
        guard FileManager.default.fileExists(atPath: config.hostRoot) else {
            throw UsageError(message: "E2E_HOST_ROOT does not exist: \(config.hostRoot)")
        }
        return config
    }

    func applyingExecOverrides(_ options: ExecOptions, to baseConfig: E2EConfig) -> E2EConfig {
        return E2EConfig(
            sshHost: baseConfig.sshHost,
            sshUser: baseConfig.sshUser,
            sshPort: baseConfig.sshPort,
            sshOpts: baseConfig.sshOpts,
            hostRoot: baseConfig.hostRoot,
            guestRoot: baseConfig.guestRoot,
            guestOut: baseConfig.guestOut,
            hostOut: baseConfig.hostOut,
            rsyncOpts: baseConfig.rsyncOpts,
            rsyncExcludes: baseConfig.rsyncExcludes,
            rsyncExcludeFile: baseConfig.rsyncExcludeFile,
            clearGuestOut: options.noClearOut ? false : baseConfig.clearGuestOut,
            timeoutSSH: options.timeoutSSH ?? baseConfig.timeoutSSH,
            printCommand: options.printCommand ? true : baseConfig.printCommand,
            traceFile: baseConfig.traceFile
        )
    }

    static func dryRun(
        guestCommand: [String],
        config: E2EConfig,
        writer: (String) -> Void = { fputs($0 + "\n", stderr) }
    ) {
        writer("[preflight] \(SSHRsync.preflightArgs(config: config).joined(separator: " "))")
        writer("[sync host->guest] \(SSHRsync.rsyncHostToGuestArgs(config: config).joined(separator: " "))")
        if config.clearGuestOut {
            writer("[clear guest out] \(SSHRsync.clearGuestOutArgs(config: config).joined(separator: " "))")
        }
        writer("[guest exec] \(SSHRsync.guestExecArgs(config: config, guestCommand: guestCommand).joined(separator: " "))")
        writer("[pull artifacts] \(SSHRsync.rsyncGuestToHostArgs(config: config).joined(separator: " "))")
    }

    private func makeTraceSink(config: E2EConfig) -> any TraceSink {
        guard !config.traceFile.isEmpty else {
            return NoopTraceSink()
        }
        return JSONLFileTraceSink(path: config.traceFile)
    }

    func runInit(baseDirectory: String = FileManager.default.currentDirectoryPath) throws {
        let fileManager = FileManager.default
        let rootURL = URL(fileURLWithPath: baseDirectory, isDirectory: true)
        let envPath = rootURL.appendingPathComponent(".e2e.env").path
        let excludesDir = rootURL.appendingPathComponent("e2e", isDirectory: true).path
        let excludesPath = rootURL.appendingPathComponent("e2e/excludes.rsync").path

        if !fileManager.fileExists(atPath: envPath) {
            let envTemplate = """
            # e2e CLI configuration
            E2E_SSH_HOST=vm.local
            E2E_SSH_USER=runner
            E2E_HOST_ROOT=.
            E2E_GUEST_ROOT=/Users/runner/work/project
            E2E_GUEST_OUT=/Users/runner/work/project/e2e-out
            E2E_HOST_OUT=./e2e-out

            # Optional
            # E2E_SSH_PORT=22
            # E2E_TIMEOUT_SSH=5
            # E2E_RSYNC_EXCLUDE_FILE=e2e/excludes.rsync
            # E2E_PRINT_COMMAND=0
            # E2E_TRACE_FILE=.e2e-trace.jsonl
            """
            try envTemplate.write(toFile: envPath, atomically: true, encoding: .utf8)
            print("[e2e] created .e2e.env")
        } else {
            print("[e2e] kept existing .e2e.env")
        }

        if !fileManager.fileExists(atPath: excludesDir) {
            try fileManager.createDirectory(atPath: excludesDir, withIntermediateDirectories: true)
        }

        if !fileManager.fileExists(atPath: excludesPath) {
            let excludesTemplate = """
            .git/
            .build/
            .e2e.env
            .e2e-trace.jsonl
            .e2e-logs/
            e2e-out/
            """
            try excludesTemplate.write(toFile: excludesPath, atomically: true, encoding: .utf8)
            print("[e2e] created e2e/excludes.rsync")
        } else {
            print("[e2e] kept existing e2e/excludes.rsync")
        }

        print("[e2e] next: edit .e2e.env, then run `e2e exec -- echo ok`")
    }

    func provisionGuestCommand(
        scriptPath: String,
        hostRoot: String,
        currentDirectory: String = FileManager.default.currentDirectoryPath
    ) throws -> [String] {
        let cwdURL = URL(fileURLWithPath: currentDirectory, isDirectory: true)
        let hostRootURL = URL(fileURLWithPath: hostRoot, relativeTo: cwdURL).standardizedFileURL
        let scriptURL = URL(fileURLWithPath: scriptPath, relativeTo: cwdURL).standardizedFileURL

        guard FileManager.default.fileExists(atPath: scriptURL.path) else {
            throw UsageError(message: "provision script does not exist: \(scriptURL.path)")
        }

        let hostComponents = hostRootURL.pathComponents
        let scriptComponents = scriptURL.pathComponents
        guard scriptComponents.starts(with: hostComponents), scriptComponents.count > hostComponents.count else {
            throw UsageError(message: "provision script must be inside E2E_HOST_ROOT")
        }

        let relativeComponents = scriptComponents.dropFirst(hostComponents.count)
        let relativePath = relativeComponents.joined(separator: "/")
        return ["bash", relativePath]
    }
}
