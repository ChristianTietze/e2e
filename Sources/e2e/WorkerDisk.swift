import Foundation

/// The disk that holds the worker root, as `df -Pk` reports it.
struct WorkerDisk: Equatable {
    let totalKB: Int
    let freeKB: Int

    private static let lowFreeKB = 50 * 1024 * 1024
    private static let lowFraction = 5

    /// Less than 50 GB and less than a fifth of the disk is free.
    var isLow: Bool { freeKB < Self.lowFreeKB && freeKB * Self.lowFraction < totalKB }

    var summary: String { "\(freeKB / 1_048_576) GB free of \(totalKB / 1_048_576) GB" }

    /// Nil for output that is not `df -Pk`'s for one file system.
    init?(dfOutput: String) {
        let lines = dfOutput.split(whereSeparator: \.isNewline)
        guard lines.count == 2 else { return nil }
        // A file system's name may contain spaces, so count from the capacity column.
        let fields = lines[1].split(separator: " ")
        guard let capacity = fields.firstIndex(where: { $0.wholeMatch(of: /\d+%/) != nil }), capacity >= 3,
              let total = Int(fields[capacity - 3]), let free = Int(fields[capacity - 1]) else { return nil }
        totalKB = total
        freeKB = free
    }

    /// The worker shell words that print a line on stderr when the current directory's disk is low.
    static let warning = """
        df -Pk . 2>/dev/null | awk 'NR == 2 { for (i = 4; i < NF && $i !~ /^[0-9]+%$/; i++) {} t = $(i-3); f = $(i-1); \
        if (f < \(lowFreeKB) && f * \(lowFraction) < t) printf "[e2e] the worker has %d GB free of %d GB; `e2e doctor` lists its largest folders\\n", f / 1048576, t / 1048576 }' >&2 || :
        """

    static func dfCommand(workerRoot: WorkerPath) -> String {
        "df -Pk \(SSHRsync.shellQuote(workerRoot.path)) 2>/dev/null || df -Pk \"$HOME\""
    }

    /// Prints the largest folders next to the worker root, then Derived Data, as `<KB>\t<date the folder itself last changed>\t<path>`.
    static func largestFoldersCommand(workerRoot: WorkerPath) -> String {
        """
        p=$(dirname \(SSHRsync.shellQuote(workerRoot.path))); [ "$p" != / ] || p=\(SSHRsync.shellQuote(workerRoot.path)); \
        e2e_size() { while IFS= read -r f; do if [ -d "$f" ]; then \
        printf '%s\\t%s\\t%s\\n' "$(du -sk "$f" 2>/dev/null | cut -f1)" "$(stat -f %Sm -t %F "$f")" "$f"; fi; done; }; \
        find -H "$p" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | e2e_size | sort -rn | head -8; \
        echo "$HOME/Library/Developer/Xcode/DerivedData" | e2e_size
        """
    }

    /// One line for each folder that `largestFoldersCommand` printed.
    static func folderLines(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: "\t", maxSplits: 2)
            guard fields.count == 3, let size = Double(fields[0]) else { return nil }
            return String(format: "%.1f GB  %@  %@", size / 1_048_576, String(fields[1]), String(fields[2]))
        }
    }
}
