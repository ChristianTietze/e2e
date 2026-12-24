import Foundation

/// Argument words as a POSIX shell reads and writes them on one command line.
struct ShellWords: Equatable, ExpressibleByArrayLiteral {
    var words: [String]

    init(_ words: [String]) {
        self.words = words
    }

    init(arrayLiteral words: String...) {
        self.words = words
    }

    /// Splits `line` into words as `sh` would without expanding anything: whitespace separates, single quotes keep everything literal, double quotes keep whitespace, and a backslash outside single quotes keeps the next character. Empty words are dropped.
    init(parsing line: String) {
        var words: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var escaping = false

        for char in line {
            if escaping {
                current.append(char)
                escaping = false
            } else if char == "\\" && !inSingle {
                escaping = true
            } else if char == "'" && !inDouble {
                inSingle.toggle()
            } else if char == "\"" && !inSingle {
                inDouble.toggle()
            } else if char.isWhitespace && !inSingle && !inDouble {
                if !current.isEmpty {
                    words.append(current)
                    current.removeAll(keepingCapacity: true)
                }
            } else {
                current.append(char)
            }
        }

        if !current.isEmpty {
            words.append(current)
        }
        self.words = words
    }

    /// One line that a POSIX shell, or zsh with its default options, splits back into `words`.
    var line: String {
        words.map(Self.quoted).joined(separator: " ")
    }

    private static func quoted(_ word: String) -> String {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@%+=:,./_-")
        // zsh replaces a word that starts with `=` by the path of the command it names.
        if !word.isEmpty, !word.hasPrefix("="), word.unicodeScalars.allSatisfy(plain.contains) {
            return word
        }
        if word.contains("'"), !word.contains(where: { "\"$`\\!".contains($0) }) {
            return "\"\(word)\""
        }
        return "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
