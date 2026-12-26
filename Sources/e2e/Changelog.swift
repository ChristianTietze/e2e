import Foundation

/// The releases CHANGELOG.md describes, oldest first; its "Unreleased" section is not one.
struct Changelog {
    struct Release {
        let version: Version
        /// The section as written, from its heading to its last line of text.
        let text: String
    }

    let releases: [Release]

    init(markdown: String) {
        var sections: [[Substring]] = []
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("## ") {
                sections.append([line])
            } else if !sections.isEmpty {
                sections[sections.count - 1].append(line)
            }
        }
        releases = sections.compactMap { lines in
            guard let name = lines[0].firstMatch(of: /^## \[([^\]]*)\]/)?.output.1, let version = Version(name) else {
                return nil
            }
            return Release(version: version, text: lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
        }.sorted { $0.version < $1.version }
    }

    /// The changelog shipped with this executable.
    static func bundled() throws -> Changelog {
        let file = Bundle.module.resourceURL!.appendingPathComponent("CHANGELOG.md")
        return Changelog(markdown: try String(contentsOf: file, encoding: .utf8))
    }

    /// Every release newer than `version`, or all of them without one.
    func releases(after version: Version?) -> [Release] {
        guard let version else { return releases }
        return releases.filter { $0.version > version }
    }
}
