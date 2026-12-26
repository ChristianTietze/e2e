import Foundation

/// The directory that config paths resolve against and that holds the project's config files.
struct ProjectDirectory {
    static let projectFile = "e2e/project.env"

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

    /// `file`'s path as messages name it: absolute in a project, where it is used from any subdirectory, else as given.
    func named(_ file: String) -> String {
        hasProjectFile ? HostPath(file, relativeTo: path).path : file
    }

    private static func hasProjectFile(_ directory: String) -> Bool {
        FileManager.default.fileExists(atPath: HostPath(projectFile, relativeTo: directory).path)
    }
}
