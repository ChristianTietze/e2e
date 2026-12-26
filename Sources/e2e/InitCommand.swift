import Foundation

/// Creates the project's config files in `directory` and leaves what exists as it is.
struct InitCommand {
    let directory: String
    var writer: (String) -> Void = { print($0) }

    private static let excludeFile = "e2e/excludes.rsync"
    private static let gitignore = "e2e/.gitignore"
    private static let ignoredPaths = ["local.env", "history/"]

    func run(environment: [String: String] = ProcessInfo.processInfo.environment) throws {
        // Such a project used e2e before, so nobody has checked its usages against this release.
        let hasUncheckedUsages = exists(ProjectDirectory.oldEnvFile) || exists(Self.excludeFile)

        try create(ProjectDirectory.projectFile, Self.projectFileTemplate(version: hasUncheckedUsages ? nil : Version.current))
        try create(Self.excludeFile, """
            .git/
            .build/
            .env
            .e2e.env
            e2e/local.env
            e2e/history/
            .e2e-trace.jsonl
            .e2e-logs/
            e2e-out/

            """)
        try ignoreHostOnlyFiles()

        writer("[e2e] next: \(nextStep(environment: environment))")
    }

    private static func projectFileTemplate(version: Version?) -> String {
        let versionLines = version.map { """
            # The e2e release that this project's scripts and agent instructions were last checked against; `e2e changelog --done` updates it.
            E2E_VERSION=\($0)
            """ } ?? """
            # Once this project's scripts and agent instructions match the installed e2e, `e2e changelog --done` adds E2E_VERSION here.
            """
        return """
            # This project's e2e config, committed. The ssh keys belong in ~/.config/e2e/worker.env, overrides for one clone in e2e/local.env.

            \(versionLines)

            # The directory on the worker that mirrors this project.
            E2E_WORKER_ROOT=

            """
    }

    private func nextStep(environment: [String: String]) -> String {
        let envFile = ProjectDirectory(containing: directory).defaultEnvFile().path
        let sources = ConfigSources.read(environment: environment, envFilePath: envFile, workingDirectory: directory)
        guard sources.setting(.workerRoot) == nil else {
            return "run `e2e doctor`"
        }
        return "run `e2e config set -e \(ProjectDirectory.projectFile) \(ConfigKey.workerRoot.rawValue) <path on the worker>`, then `e2e doctor`"
    }

    private func create(_ file: String, _ content: String) throws {
        guard !exists(file) else {
            writer("[e2e] kept existing \(file)")
            return
        }
        try write(content, to: file)
        writer("[e2e] created \(file)")
    }

    private func ignoreHostOnlyFiles() throws {
        guard exists(Self.gitignore) else {
            try create(Self.gitignore, Self.ignoredPaths.joined(separator: "\n") + "\n")
            return
        }
        let content = try String(contentsOfFile: path(Self.gitignore), encoding: .utf8)
        let present = content.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let missing = Self.ignoredPaths.filter { !present.contains($0) }
        guard !missing.isEmpty else {
            writer("[e2e] kept existing \(Self.gitignore)")
            return
        }
        let separator = content.isEmpty || content.last?.isNewline == true ? "" : "\n"
        try write(content + separator + missing.joined(separator: "\n") + "\n", to: Self.gitignore)
        writer("[e2e] added \(missing.joined(separator: " and ")) to \(Self.gitignore)")
    }

    private func write(_ content: String, to file: String) throws {
        let folder = (path(file) as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try content.write(toFile: path(file), atomically: true, encoding: .utf8)
    }

    private func exists(_ file: String) -> Bool {
        FileManager.default.fileExists(atPath: path(file))
    }

    private func path(_ file: String) -> String {
        HostPath(file, relativeTo: directory).path
    }
}
