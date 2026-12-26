import Foundation

/// `e2e changelog`; it does not load the config, so it also works while a retired key keeps the config from loading.
struct ChangelogCommand {
    enum Action {
        /// Print the releases after `since`, or after the project's `E2E_VERSION` when nil.
        case show(since: Version?)
        /// Set the project's `E2E_VERSION` to this build's version.
        case done
    }

    struct NoProjectFile: Error, LocalizedError {
        var errorDescription: String? {
            "no \(ProjectDirectory.projectFile) here or in a parent directory of this checkout to record the release in; run `e2e init`"
        }
    }

    let project: ProjectDirectory

    func run(_ action: Action) throws {
        switch action {
        case .done:
            try recordCurrentVersion()
        case let .show(since?):
            show(try Changelog.bundled().releases(after: since), otherwise: "no releases after \(since); e2e is \(Version.current)")
        case .show(nil):
            let usages = try ConfigFile.projectFile(of: project)?.usagesVersion()
            let releases = try Changelog.bundled().releases(after: usages)
            show(releases, otherwise: Self.notice(forUsagesAt: usages) ?? "project usages are current at \(Version.current)")
            if project.hasProjectFile, !releases.isEmpty {
                fflush(stdout)
                fputs("[e2e] next: update the project's scripts and agent instructions to match, then run `e2e changelog --done`\n", stderr)
            }
        }
    }

    /// What to tell a project whose usages were last checked against `usages`, or never; nil when that is this build's version.
    static func notice(forUsagesAt usages: Version?) -> String? {
        let current = Version.current
        guard let usages else {
            return "project usages have no \(ConfigKey.version.rawValue), e2e is \(current); run `e2e changelog`"
        }
        if usages == current { return nil }
        return "project usages are at \(usages), e2e is \(current); \(usages < current ? "run `e2e changelog`" : "update e2e")"
    }

    private func recordCurrentVersion() throws {
        guard project.hasProjectFile else {
            throw NoProjectFile()
        }
        let path = project.named(ProjectDirectory.projectFile)
        let content = try String(contentsOfFile: path, encoding: .utf8)
        let updated = Self.setting(Version.current, in: content)
        if updated != content {
            try updated.writeConfigFile(path)
        }
        print("[e2e] \(ConfigKey.version.rawValue) is \(Version.current) in \(path)")
    }

    /// `projectFile` with `version` as the value of its `E2E_VERSION` lines, which keep their comments, or in a new last line.
    private static func setting(_ version: Version, in projectFile: String) -> String {
        let line = /^(?<key>[ \t]*(?:export )?[ \t]*E2E_VERSION[ \t]*=).*?(?<comment>[ \t]+#.*)?$/.anchorsMatchLineEndings()
        guard projectFile.contains(line) else {
            let separator = projectFile.isEmpty || projectFile.last?.isNewline == true ? "" : "\n"
            return projectFile + separator + "\(ConfigKey.version.rawValue)=\(version)\n"
        }
        return projectFile.replacing(line) { "\($0.key)\(version)\($0.comment ?? "")" }
    }

    private func show(_ releases: [Changelog.Release], otherwise message: String) {
        if releases.isEmpty {
            fputs("[e2e] \(message)\n", stderr)
        } else {
            print(releases.map(\.text).joined(separator: "\n\n"))
        }
    }
}
