import Foundation

/// The history's run folders: each run keeps a copy of host out as it stood after the pull.
struct RunHistory {
    let directory: HostPath
    let hostOut: HostPath

    init(config: E2EConfig) {
        directory = config.historyDir
        hostOut = config.hostOut
    }

    /// The new run folder `runs/<start>-<id>` holding host out's contents, or an empty one when host out does not exist.
    func save(startedAt: Date, id: String = String(UUID().uuidString.prefix(8)).lowercased()) throws -> HostPath {
        let runs = URL(fileURLWithPath: directory.path, isDirectory: true).appendingPathComponent("runs", isDirectory: true)
        try FileManager.default.createDirectory(at: runs, withIntermediateDirectories: true)
        let folder = runs.appendingPathComponent("\(Self.folderTimestamp(startedAt))-\(id)", isDirectory: true)
        if FileManager.default.fileExists(atPath: hostOut.path) {
            try FileManager.default.copyItem(at: URL(fileURLWithPath: hostOut.path, isDirectory: true), to: folder)
        } else {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        }
        return HostPath(folder.path, relativeTo: "/")
    }

    /// UTC, sortable and safe in file names, for example `20261127T162500.123Z`.
    static func folderTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss.SSS'Z'"
        return formatter.string(from: date)
    }
}
