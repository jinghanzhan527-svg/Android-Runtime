import Foundation
import Darwin

@main struct InteropCLI {
    static func main() {
        let check = runInteropChecks()
        print(check.report)
        print("Interop: \(check.passed)/\(check.total)")
        if check.passed != check.total { exit(1) }
    }
}
