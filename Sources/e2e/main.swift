import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

let cli = CLI()
let exitCode = await cli.run()
exit(exitCode)
