import Foundation
import Testing
@testable import e2e

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

@Suite("Process Runner", .serialized)
struct ProcessRunnerSuite {
    @Test
    func `successful command returns zero`() async throws {
        let status = try await ProcessRunner.run(["/usr/bin/true"])
        #expect(status == 0)
    }

    @Test
    func `failing command returns non-zero`() async throws {
        let status = try await ProcessRunner.run(["/usr/bin/false"])
        #expect(status != 0)
    }

    @Test
    func `run streams child stdout and stderr`() async throws {
        let captured = try await captureStandardStreams {
            let status = try await ProcessRunner.run([
                "/bin/sh",
                "-c",
                "printf 'streamed-stdout'; printf 'streamed-stderr' 1>&2"
            ])
            #expect(status == 0)
        }

        #expect(captured.stdout.contains("streamed-stdout"))
        #expect(captured.stderr.contains("streamed-stderr"))
    }

    @Test
    func `run capturing output does not stream and returns buffers`() async throws {
        let captured = try await captureStandardStreams {
            let result = try await ProcessRunner.runCapturingOutput([
                "/bin/sh",
                "-c",
                "printf 'captured-stdout'; printf 'captured-stderr' 1>&2"
            ])

            #expect(result.exitCode == 0)
            #expect(result.stdout.contains("captured-stdout"))
            #expect(result.stderr.contains("captured-stderr"))
        }

        #expect(!captured.stdout.contains("captured-stdout"))
        #expect(!captured.stderr.contains("captured-stderr"))
    }

    private func captureStandardStreams(
        _ body: () async throws -> Void
    ) async throws -> (stdout: String, stderr: String) {
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        let savedStdout = dup(STDOUT_FILENO)
        let savedStderr = dup(STDERR_FILENO)
        #expect(savedStdout >= 0)
        #expect(savedStderr >= 0)
        guard savedStdout >= 0, savedStderr >= 0 else {
            throw NSError(domain: "ProcessRunnerTests", code: 1)
        }

        fflush(stdout)
        fflush(stderr)
        _ = dup2(stdoutPipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        _ = dup2(stderrPipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)

        do {
            try await body()
        } catch {
            fflush(stdout)
            fflush(stderr)
            _ = dup2(savedStdout, STDOUT_FILENO)
            _ = dup2(savedStderr, STDERR_FILENO)
            close(savedStdout)
            close(savedStderr)
            stdoutPipe.fileHandleForWriting.closeFile()
            stderrPipe.fileHandleForWriting.closeFile()
            throw error
        }

        fflush(stdout)
        fflush(stderr)
        _ = dup2(savedStdout, STDOUT_FILENO)
        _ = dup2(savedStderr, STDERR_FILENO)
        close(savedStdout)
        close(savedStderr)
        stdoutPipe.fileHandleForWriting.closeFile()
        stderrPipe.fileHandleForWriting.closeFile()

        let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        return (
            String(decoding: outData, as: UTF8.self),
            String(decoding: errData, as: UTF8.self)
        )
    }
}
