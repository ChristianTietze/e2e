import Foundation

struct CLI {
    /// BSD-style usage error exit code used by argument parsers.
    static let usageExitCode: Int32 = 2

    enum ParsedCommand {
        case exec(ExecInvocation)
    }

    struct ExecInvocation {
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
                let config = try ConfigLoader.load()
                return try await ExecCommand.run(
                    invocation.guestCommand,
                    config: config,
                    clearGuestOut: config.clearGuestOut
                )
            }
        } catch let error as UsageError {
            fputs("error: \(error.message)\n", stderr)
            fputs("usage: e2e exec -- <command...>\n", stderr)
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
            return try parseExec(arguments: Array(userArguments.dropFirst()))
        default:
            throw UsageError(message: "unknown command '\(command)'")
        }
    }

    private func parseExec(arguments: [String]) throws -> ParsedCommand {
        guard let separatorIndex = arguments.firstIndex(of: "--") else {
            throw UsageError(message: "missing '--' separator before guest command")
        }

        let guestCommand = Array(arguments[(separatorIndex + 1)...])
        guard !guestCommand.isEmpty else {
            throw UsageError(message: "missing guest command after '--'")
        }

        return .exec(ExecInvocation(guestCommand: guestCommand))
    }
}
