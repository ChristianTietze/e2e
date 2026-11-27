/// A directory as an rsync source or destination argument, always written with a trailing slash.
///
/// rsync copies a source with a trailing slash as the directory's contents, and a source without one as the directory itself, one level deeper at the destination. See https://download.samba.org/pub/rsync/rsync.1#USAGE.
enum RsyncDirectory {
    case host(HostPath)
    /// A worker directory, reached through rsync's `-e` remote shell.
    case worker(WorkerPath, on: WorkerConnection)

    var argument: String {
        switch self {
        case let .host(directory):
            Self.withTrailingSlash(directory.path)
        case let .worker(directory, ssh):
            "\(ssh.login):\(Self.withTrailingSlash(directory.path))"
        }
    }

    private static func withTrailingSlash(_ path: String) -> String {
        path.hasSuffix("/") ? path : "\(path)/"
    }
}
