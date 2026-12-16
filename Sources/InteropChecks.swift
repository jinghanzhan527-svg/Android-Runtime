import Foundation

func runInteropChecks() -> (passed: Int, total: Int, report: String) {
    let cases: [(UInt64, UInt32, UInt64)] = [
        (42, 0, 42),
        (42, 1, 1083814273),
        (42, 10, 7003192425214663188),
        (42, 1000, 14143665198645441394),
        (42, 100000, 2232579307044091466),
        (18446744073709551615, 32, 206521685085889567)
    ]
    var passed = 0
    var lines: [String] = []
    for (seed, count, expected) in cases {
        var swift = seed
        for _ in 0..<count {
            swift = swift &* 1_664_525 &+ 1_013_904_223
        }
        let c = runtime_probe(seed, count)
        let ok = c == expected && swift == expected
        if ok { passed += 1 }
        lines.append("\(ok ? "PASS" : "FAIL"): n=\(count), C=\(c), Swift=\(swift)")
    }
    return (passed, cases.count, lines.joined(separator: "\n"))
}
