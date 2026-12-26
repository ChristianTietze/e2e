import Foundation

/// `e2e changelog`; it does not load the config, so it also works while a retired key keeps the config from loading.
struct ChangelogCommand {
    enum Action {
        /// Print the releases after `since`, or after the project's `E2E_VERSION` when nil.
        case show(since: Version?)
    }

    let project: ProjectDirectory

    func run(_ action: Action) throws {
        let changelog = try Changelog.bundled()
        switch action {
        case let .show(since?):
            show(changelog.releases(after: since), otherwise: "no releases after \(since); e2e is \(Version.current)")
        case .show(nil):
            let usages = try ConfigFile.projectFile(of: project)?.usagesVersion()
            let message = if let usages, usages > Version.current {
                "project usages are at \(usages), e2e is \(Version.current); update e2e"
            } else {
                "project usages are current at \(Version.current)"
            }
            show(changelog.releases(after: usages), otherwise: message)
        }
    }

    private func show(_ releases: [Changelog.Release], otherwise message: String) {
        if releases.isEmpty {
            fputs("[e2e] \(message)\n", stderr)
        } else {
            print(releases.map(\.text).joined(separator: "\n\n"))
        }
    }
}
