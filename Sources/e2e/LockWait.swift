/// How long a run or hold waits for a held screen lock before it gives up; zero gives up at once.
struct LockWait: BoundedInteger, Equatable {
    static let allowed = 0...Int.max
    let seconds: Int

    init?(_ seconds: Int) {
        guard Self.allowed.contains(seconds) else {
            return nil
        }
        self.seconds = seconds
    }
}
