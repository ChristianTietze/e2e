import Foundation

/// The history's run folders: each run keeps a copy of host out as it stood after the pull.
struct RunHistory {
    let directory: HostPath
    let hostOut: HostPath

    /// A run folder that could not be written; host out is untouched.
    struct SaveFailure: Error, CustomStringConvertible {
        let folder: HostPath
        let directory: HostPath
        let hostOut: HostPath
        let reason: String

        var saveFailureMessage: String {
            "run folder \(folder.path) not saved (E2E_HISTORY_DIR=\(directory.path)): \(reason)."
        }

        var description: String {
            "\(saveFailureMessage) Host out still holds the pulled files at \(hostOut.path)."
        }
    }

    init(config: E2EConfig) {
        directory = config.historyDir
        hostOut = config.hostOut
    }

    /// The new run folder `runs/<start>-<id>` holding host out's contents, or an empty one when host out does not exist.
    func save(startedAt: Date, id: String) throws(SaveFailure) -> HostPath {
        let runs = URL(fileURLWithPath: directory.path, isDirectory: true).appendingPathComponent("runs", isDirectory: true)
        let folder = runs.appendingPathComponent("\(Self.folderTimestamp(startedAt))-\(id)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: runs, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: hostOut.path) {
                // copyItem copies a symlink as a link, which the next pull would then write through.
                try FileManager.default.copyItem(at: URL(fileURLWithPath: hostOut.resolved.path, isDirectory: true), to: folder)
            } else {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            }
        } catch {
            throw SaveFailure(
                folder: HostPath(folder.path, relativeTo: "/"),
                directory: directory,
                hostOut: hostOut,
                reason: error.localizedDescription.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            )
        }
        return HostPath(folder.path, relativeTo: "/")
    }

    /// A new run's ID, for example `487edce1`: it names the run folder and the run's record on the worker.
    static func newRunID() -> String {
        String(UUID().uuidString.prefix(8)).lowercased()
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
