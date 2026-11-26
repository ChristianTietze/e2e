/// Argument words as rsync reads them from the one command string its `--rsh` (`-e`) option takes.
///
/// rsync splits that string itself, not through a shell: unquoted spaces separate words, single or double quotes keep whitespace in a word, a doubled quote inside a quoted word stands for one quote character, and backslashes are literal. See https://download.samba.org/pub/rsync/rsync.1#opt--rsh. macOS's openrsync also splits unquoted words at tabs.
struct RsyncWords: Equatable, ExpressibleByArrayLiteral {
    var words: [String]

    init(_ words: [String]) {
        self.words = words
    }

    init(arrayLiteral words: String...) {
        self.words = words
    }

    /// One `--rsh` string that rsync splits back into `words`.
    var line: String {
        words.map(Self.quoted).joined(separator: " ")
    }

    private static func quoted(_ word: String) -> String {
        guard word.isEmpty || word.contains(where: { $0.isWhitespace || $0 == "'" || $0 == "\"" }) else {
            return word
        }
        return "'" + word.replacingOccurrences(of: "'", with: "''") + "'"
    }
}
