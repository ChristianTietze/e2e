import Foundation
import Testing

@Suite("Default directories End-to-End")
struct DefaultDirectoriesEndToEndTests {
    private let e2e: EndToEndHarness

    init() throws {
        e2e = try EndToEndHarness()
    }

    /// The sandbox host root as the binary sees it as its working directory.
    private func workingDirectory() throws -> String {
        let resolved = try #require(realpath(e2e.hostRoot.path, nil))
        defer { free(resolved) }
        return String(cString: resolved)
    }

    @Test
    func `without host root and host out, config shows the working directory and its e2e-out as defaults`() async throws {
        let unset = ["E2E_HOST_ROOT", "E2E_HOST_OUT"]

        let hostRoot = try await e2e.run(["config", "E2E_HOST_ROOT"], unset: unset)
        let hostOut = try await e2e.run(["config", "E2E_HOST_OUT"], unset: unset)

        let directory = try workingDirectory()
        #expect(hostRoot.stdout == "\(directory) (default)\n")
        #expect(hostOut.stdout == "\(directory)/e2e-out (default)\n")
    }
}
