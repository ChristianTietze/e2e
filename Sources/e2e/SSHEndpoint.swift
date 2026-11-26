/// The guest as ssh reaches it: a user on a host and port, and how long connecting may take.
struct SSHEndpoint: Equatable {
    struct Port: BoundedInteger, Equatable {
        static let allowed = 1...65535
        let number: Int

        init?(_ number: Int) {
            guard Self.allowed.contains(number) else {
                return nil
            }
            self.number = number
        }
    }

    /// Seconds ssh may take to connect and finish its handshake, as ssh's `ConnectTimeout` option.
    struct ConnectTimeout: BoundedInteger, Equatable {
        static let allowed = 1...Int.max
        let seconds: Int

        init?(_ seconds: Int) {
            guard Self.allowed.contains(seconds) else {
                return nil
            }
            self.seconds = seconds
        }
    }

    let user: String
    let host: String
    let port: Port
    let connectTimeout: ConnectTimeout

    /// The `user@host` argument ssh and rsync connect to.
    var destination: String {
        "\(user)@\(host)"
    }

    /// The ssh options that select the port and bound the time to connect.
    var options: [String] {
        ["-p", String(port.number), "-o", "ConnectTimeout=\(connectTimeout.seconds)"]
    }
}

/// An integer setting that accepts only the values in `allowed`.
protocol BoundedInteger {
    static var allowed: ClosedRange<Int> { get }
    init?(_ value: Int)
}
