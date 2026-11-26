/// The guest as ssh reaches it: a user on a host and port, and how long connecting may take.
struct SSHEndpoint: Equatable {
    let user: String
    let host: String
    let port: Int
    let connectTimeoutSeconds: Int

    /// The `user@host` argument ssh and rsync connect to.
    var destination: String {
        "\(user)@\(host)"
    }

    /// The ssh options that select the port and bound the time to connect.
    var options: [String] {
        ["-p", String(port), "-o", "ConnectTimeout=\(connectTimeoutSeconds)"]
    }
}
