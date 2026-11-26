/// A directory as an rsync source or destination argument, always written with a trailing slash.
///
/// rsync copies a source with a trailing slash as the directory's contents, and a source without one as the directory itself, one level deeper at the destination. See https://download.samba.org/pub/rsync/rsync.1#USAGE.
enum RsyncEndpoint {
    case host(HostPath)
    /// A guest directory, reached as `destination` (`user@host`) through rsync's `-e` remote shell.
    case guest(GuestPath, destination: String)

    var argument: String {
        switch self {
        case let .host(directory):
            Self.withTrailingSlash(directory.path)
        case let .guest(directory, destination):
            "\(destination):\(Self.withTrailingSlash(directory.path))"
        }
    }

    private static func withTrailingSlash(_ path: String) -> String {
        path.hasSuffix("/") ? path : "\(path)/"
    }
}
