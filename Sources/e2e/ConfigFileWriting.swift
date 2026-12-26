import Foundation

extension String {
    /// Replaces the file at `path` atomically. A symlink there stays, and the file it leads to is replaced, or created when missing.
    func writeConfigFile(_ path: String) throws {
        var file = path
        while let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: file) {
            let folder = (file as NSString).deletingLastPathComponent as NSString
            file = destination.hasPrefix("/") ? destination : folder.appendingPathComponent(destination)
        }
        try write(toFile: file, atomically: true, encoding: .utf8)
    }
}
