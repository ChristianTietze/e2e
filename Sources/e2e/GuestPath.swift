/// A path on the guest, kept as configured: the host never normalizes or resolves it, because only the guest's file system can.
struct GuestPath: Equatable {
    let path: String
}
