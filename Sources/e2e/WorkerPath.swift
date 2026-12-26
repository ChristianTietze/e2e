/// A path on the worker, kept as configured: the host never normalizes or resolves it, because only the worker's file system can.
struct WorkerPath: Equatable {
    let path: String

    /// The path of `name` inside this directory.
    func appending(_ name: String) -> WorkerPath {
        WorkerPath(path: path.hasSuffix("/") ? path + name : "\(path)/\(name)")
    }
}
