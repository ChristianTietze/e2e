/// A path on the worker, kept as configured: the host never normalizes or resolves it, because only the worker's file system can.
struct WorkerPath: Equatable {
    let path: String

    /// The path of `name` inside this directory.
    func appending(_ name: String) -> WorkerPath {
        WorkerPath(path: path.hasSuffix("/") ? path + name : "\(path)/\(name)")
    }

    /// This path relative to `directory` when, as written, it lies strictly inside; else nil.
    /// Also nil when a `..` follows, since only the worker knows where that leads.
    func relativePath(in directory: WorkerPath) -> String? {
        guard path.hasPrefix("/") == directory.path.hasPrefix("/") else { return nil }
        let names = names, directoryNames = directory.names
        guard names.starts(with: directoryNames) else { return nil }
        let rest = names.dropFirst(directoryNames.count)
        return rest.isEmpty || rest.contains("..") ? nil : rest.joined(separator: "/")
    }

    private var names: [Substring] {
        path.split(separator: "/").filter { $0 != "." }
    }
}
