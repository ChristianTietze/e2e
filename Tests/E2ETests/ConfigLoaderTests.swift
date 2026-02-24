import Testing
@testable import e2e

@Suite("Config Loader")
struct ConfigLoaderSuite {
    @Test
    func `load currently throws until implemented`() {
        #expect(throws: Error.self) {
            _ = try ConfigLoader.load()
        }
    }
}
