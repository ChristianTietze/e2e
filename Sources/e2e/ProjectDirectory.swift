import Foundation

/// The directory that config paths resolve against and that holds the project's config files.
struct ProjectDirectory {
    static let projectFile = "e2e/project.env"
    static let localFile = "e2e/local.env"
    static let history = "e2e/history"
    /// The history's name in the host root of a project without a project file.
    static let oldHistory = "e2e-history"
    /// What `e2e/local.env` replaces; read while a project has no local file.
    static let oldEnvFile = ".e2e.env"

    let path: String
    let hasProjectFile: Bool
    /// The nearest directory from the working directory up to, but not including, `path` that has a `.e2e.env`, which is not read.
    private let directoryWithUnreadEnvFile: String?

    /// The nearest of `workingDirectory` and its parents that holds `e2e/project.env`, else `workingDirectory` itself.
    /// The search ends at the root of a Git checkout, so a worktree or repository inside another checkout is not part of that one's project.
    init(containing workingDirectory: String) {
        var candidate = workingDirectory
        var withOldEnvFile: String?
        while !Self.exists(Self.projectFile, in: candidate) {
            let parent = (candidate as NSString).deletingLastPathComponent
            guard !parent.isEmpty, parent != candidate, !Self.exists(".git", in: candidate) else {
                path = workingDirectory
                hasProjectFile = false
                directoryWithUnreadEnvFile = nil
                return
            }
            if withOldEnvFile == nil, Self.exists(Self.oldEnvFile, in: candidate) {
                withOldEnvFile = candidate
            }
            candidate = parent
        }
        path = candidate
        hasProjectFile = true
        directoryWithUnreadEnvFile = withOldEnvFile
    }

    /// The env file to use when `--env-file` names none, and what to tell the user about each `.e2e.env` found.
    func defaultEnvFile() -> (path: String, notices: [String]) {
        let unread = directoryWithUnreadEnvFile.map {
            ["\(HostPath(Self.oldEnvFile, relativeTo: $0).path) is not read, because \($0) belongs to the project in \(path); "
                + "to keep it a project of its own, run `e2e init` in \($0)"]
        } ?? []
        let local = named(Self.localFile)
        let old = named(Self.oldEnvFile)
        guard Self.exists(Self.oldEnvFile, in: path) else {
            return (local, unread)
        }
        if Self.exists(Self.localFile, in: path) {
            return (local, unread + ["\(old) is not read, because \(local) exists; move what you still need and delete \(old)"])
        }
        return (old, unread + ["\(old) is still read, but its places are new: move the project's keys to \(named(Self.projectFile)), "
            + "this clone's overrides to \(local) and the ssh keys to ~/.config/e2e/worker.env"])
    }

    /// `file`'s path as messages name it: absolute in a project, where it is used from any subdirectory, else as given.
    func named(_ file: String) -> String {
        hasProjectFile ? HostPath(file, relativeTo: path).path : file
    }

    private static func exists(_ file: String, in directory: String) -> Bool {
        FileManager.default.fileExists(atPath: HostPath(file, relativeTo: directory).path)
    }
}
