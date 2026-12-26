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

    /// The nearest of `workingDirectory` and its parents that holds `e2e/project.env`, else `workingDirectory` itself.
    init(containing workingDirectory: String) {
        var candidate = workingDirectory
        while !Self.hasProjectFile(candidate) {
            let parent = (candidate as NSString).deletingLastPathComponent
            guard !parent.isEmpty, parent != candidate else {
                path = workingDirectory
                hasProjectFile = false
                return
            }
            candidate = parent
        }
        path = candidate
        hasProjectFile = true
    }

    /// The env file to use when `--env-file` names none, and what to tell the user while the project still has `.e2e.env`.
    func defaultEnvFile() -> (path: String, notice: String?) {
        let local = named(Self.localFile)
        let old = named(Self.oldEnvFile)
        guard exists(Self.oldEnvFile) else {
            return (local, nil)
        }
        if exists(Self.localFile) {
            return (local, "\(old) is not read, because \(local) exists; move what you still need and delete \(old)")
        }
        return (old, "\(old) is still read, but its places are new: move the project's keys to \(named(Self.projectFile)), "
            + "this clone's overrides to \(local) and the ssh keys to ~/.config/e2e/worker.env")
    }

    /// `file`'s path as messages name it: absolute in a project, where it is used from any subdirectory, else as given.
    func named(_ file: String) -> String {
        hasProjectFile ? HostPath(file, relativeTo: path).path : file
    }

    private func exists(_ file: String) -> Bool {
        FileManager.default.fileExists(atPath: HostPath(file, relativeTo: path).path)
    }

    private static func hasProjectFile(_ directory: String) -> Bool {
        FileManager.default.fileExists(atPath: HostPath(projectFile, relativeTo: directory).path)
    }
}
