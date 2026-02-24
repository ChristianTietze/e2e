import Foundation

struct CLI {
    /// BSD-style usage error exit code used by argument parsers.
    static let usageExitCode: Int32 = 2

    enum ParsedCommand {
        case exec(ExecInvocation)
    }

    struct ExecOptions: Equatable {
        var noClearOut: Bool = false
        var printCommand: Bool = false
        var envFile: String?
        var timeoutSSH: Int?
    }

    struct ExecInvocation {
        let options: ExecOptions
        let guestCommand: [String]
    }

    struct UsageError: Error, LocalizedError {
        let message: String

        var errorDescription: String? { message }
        var exitCode: Int32 { CLI.usageExitCode }
    }

    func run(arguments: [String] = CommandLine.arguments) async -> Int32 {
        do {
            let command = try parse(arguments: arguments)
            switch command {
            case let .exec(invocation):
                let config = try loadConfig(for: invocation.options)
                let traceSink = makeTraceSink(config: config)
                return try await ExecCommand.run(
                    invocation.guestCommand,
                    config: config,
                    clearGuestOut: config.clearGuestOut,
                    traceSink: traceSink
                )
            }
        } catch let error as UsageError {
            fputs("error: \(error.message)\n", stderr)
            fputs("usage: e2e exec -- <command...>\n", stderr)
            return error.exitCode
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
            throw UsageError(message: "missing command")
        }

        switch command {
        case "exec":
            let invocation = try parseExecInvocation(arguments: Array(userArguments.dropFirst()))
            return .exec(invocation)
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
            case "--print-command":
                options.printCommand = true
                index += 1
            case "--env-file":
                guard index + 1 < arguments.count else {
                    throw UsageError(message: "missing value for --env-file")
                }
                options.envFile = arguments[index + 1]
                index += 2
            case "--timeout-ssh":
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

    private func loadConfig(for options: ExecOptions) throws -> E2EConfig {
        let baseConfig: E2EConfig
        if let envFile = options.envFile {
            let dotenv = loadDotenvFile(at: envFile)
            baseConfig = try ConfigLoader.load(from: ProcessInfo.processInfo.environment, dotenv: dotenv)
        } else {
            baseConfig = try ConfigLoader.load()
        }

        return applyingExecOverrides(options, to: baseConfig)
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
            logDir: baseConfig.logDir,
            saveLog: baseConfig.saveLog,
            printCommand: options.printCommand ? true : baseConfig.printCommand,
            traceFile: baseConfig.traceFile
        )
    }

    private func makeTraceSink(config: E2EConfig) -> any TraceSink {
        guard !config.traceFile.isEmpty else {
            return NoopTraceSink()
        }
        return JSONLFileTraceSink(path: config.traceFile)
    }

    private func loadDotenvFile(at path: String) -> [String: String] {
        guard FileManager.default.fileExists(atPath: path),
              let content = try? String(contentsOfFile: path, encoding: .utf8)
        else {
            return [:]
        }

        var result: [String: String] = [:]
        for rawLine in content.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }

            let normalizedLine = trimmed.hasPrefix("export ") ? String(trimmed.dropFirst(7)) : String(trimmed)
            guard let separatorIndex = normalizedLine.firstIndex(of: "=") else {
                continue
            }

            let key = String(normalizedLine[..<separatorIndex]).trimmingCharacters(in: .whitespaces)
            let valueStart = normalizedLine.index(after: separatorIndex)
            let value = String(normalizedLine[valueStart...]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else {
                continue
            }
            result[key] = value
        }

        return result
    }
}
