/// The name of a worker lock that runs share whatever their worker root: one or more ASCII letters, digits, `.`, `_` or `-`.
struct LockName: Equatable {
    let name: String

    /// What a raw value must be, as in "set E2E_LOCK_NAME to …".
    static let requirement = "one or more ASCII letters, digits, '.', '_' or '-'"

    init?(_ raw: String) {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        guard !raw.isEmpty, raw.allSatisfy(allowed.contains) else { return nil }
        name = raw
    }
}
