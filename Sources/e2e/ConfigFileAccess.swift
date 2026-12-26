import Foundation

/// The file that writing to `path` changes: where a symlink there leads, which may be missing, else `path` itself.
func configFileDestination(_ path: String) -> String {
    var file = path
    // The system gives up on a longer chain or a loop too.
    for _ in 0..<32 {
        guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: file) else { break }
        let folder = HostPath((file as NSString).deletingLastPathComponent, relativeTo: FileManager.default.currentDirectoryPath).resolved
        file = destination.hasPrefix("/") ? destination : (folder.path as NSString).appendingPathComponent(destination)
    }
    return file
}

struct ConfigFileReadFailure: Error, LocalizedError {
    let errorDescription: String?
}

extension String {
    /// The text of the file, device or pipe at `path`, or nil when there is none; throws when it cannot be read as UTF-8.
    static func configFileContents(_ path: String) throws -> String? {
        let descriptor = open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else {
            if [ENOENT, ENOTDIR].contains(errno) { return nil }
            throw ConfigFileReadFailure(errorDescription: String(cString: strerror(errno)))
        }
        defer { close(descriptor) }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            if count == 0 { break }
            if count < 0 {
                if errno == EINTR { continue }
                throw ConfigFileReadFailure(errorDescription: String(cString: strerror(errno)))
            }
            data.append(contentsOf: buffer[..<count])
        }
        guard let content = String(data: data, encoding: .utf8) else {
            throw ConfigFileReadFailure(errorDescription: "not UTF-8 text")
        }
        return content
    }

    /// Replaces the file at `path` atomically. A symlink there stays, and the file it leads to is replaced, or created with its folder when missing.
    func writeConfigFile(_ path: String) throws {
        let file = configFileDestination(path)
        let folder = URL(fileURLWithPath: file).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try write(toFile: file, atomically: true, encoding: .utf8)
    }
}
