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

    /// Whether one of the two paths contains the other.
    func overlaps(_ other: HostPath) -> Bool {
        contains(other) || other.contains(self)
    }

    /// This path relative to `directory` when it lies strictly inside, also when one of the two leads there through a symlink; else nil.
    /// Names that exist are spelled as the disk stores them, since rsync compares bytes and macOS ignores case and Unicode form.
    func relativePath(in directory: HostPath) -> String? {
        lexicalPath(in: directory) ?? withResolvedParent.lexicalPath(in: directory.resolved)
    }

    private func lexicalPath(in directory: HostPath) -> String? {
        guard directory.contains(self), self != directory else {
            return nil
        }
        var parent = URL(fileURLWithPath: directory.path)
        return path.split(separator: "/").dropFirst(directory.path.split(separator: "/").count).map { name in
            parent.appendPathComponent(String(name))
            return (try? parent.resourceValues(forKeys: [.nameKey]).name) ?? String(name)
        }.joined(separator: "/")
    }

    /// The parent resolved and the last component as it is, so a symlink is named and not what it points to.
    private var withResolvedParent: HostPath {
        let url = URL(fileURLWithPath: path)
        return path == "/" ? self : HostPath(url.lastPathComponent, relativeTo: HostPath(url.deletingLastPathComponent().path, relativeTo: "/").resolved.path)
    }

    /// This path with symlinks resolved as far as it exists.
    var resolved: HostPath {
        guard let real = realpath(path, nil) else {
            return withResolvedParent
        }
        defer { free(real) }
        return HostPath(String(cString: real), relativeTo: "/")
    }
}
