import Foundation

/// The file that writing to `path` changes: where a symlink there leads, which may be missing, else `path` itself.
func configFileDestination(_ path: String) -> String {
    var file = path
    // The system gives up on a longer chain or a loop too.
    for _ in 0..<32 {
        guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: file) else { break }
        let folder = (file as NSString).deletingLastPathComponent as NSString
        file = destination.hasPrefix("/") ? destination : folder.appendingPathComponent(destination)
    }
    return file
}

extension String {
    /// Replaces the file at `path` atomically. A symlink there stays, and the file it leads to is replaced, or created with its folder when missing.
    func writeConfigFile(_ path: String) throws {
        let file = configFileDestination(path)
        let folder = URL(fileURLWithPath: file).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try write(toFile: file, atomically: true, encoding: .utf8)
    }
}
