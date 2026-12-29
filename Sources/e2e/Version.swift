/// A release of e2e, written `X.Y.Z`.
struct Version: Comparable, CustomStringConvertible {
    /// The SemVer of this build; it must match the newest `## [X.Y.Z]` heading in CHANGELOG.md.
    static let current = Version(major: 0, minor: 18, patch: 0)

    let major: Int
    let minor: Int
    let patch: Int

    var description: String { "\(major).\(minor).\(patch)" }

    static func < (lhs: Version, rhs: Version) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

extension Version {
    /// Nil unless `text` is exactly three numbers without leading zeros, separated by dots.
    init?(_ text: some StringProtocol) {
        let numbers = text.split(separator: ".", omittingEmptySubsequences: false).compactMap { Int($0) }
        guard numbers.count == 3, numbers.allSatisfy({ $0 >= 0 }) else { return nil }
        self.init(major: numbers[0], minor: numbers[1], patch: numbers[2])
        guard description == text else { return nil }
    }
}
