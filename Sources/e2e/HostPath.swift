import Foundation

/// An absolute path on the host, with `~` expanded and `.` and `..` removed lexically, so it never depends on what exists on disk.
struct HostPath: Equatable {
    let path: String

    /// `path` resolved against `workingDirectory` when it is relative.
    init(_ path: String, relativeTo workingDirectory: String) {
        let expandedPath = NSString(string: path).expandingTildeInPath
        let base = URL(fileURLWithPath: workingDirectory, isDirectory: true)
        self.path = URL(fileURLWithPath: expandedPath, relativeTo: base).absoluteURL.standardized.path
    }

    /// Whether `other` is this path or lies below it, compared by path component.
    func contains(_ other: HostPath) -> Bool {
        let components = path.split(separator: "/")
        return Array(other.path.split(separator: "/").prefix(components.count)) == components
    }
}
