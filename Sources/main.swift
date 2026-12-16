import SwiftUI
@main struct RuntimeProbeApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}
struct ContentView: View {
    @State private var result = "尚未測試"
    var body: some View {
        VStack(spacing: 20) {
            Text("Runtime Engine Probe 0.0.12").font(.title2)
            Button("執行 Swift / C 測試") {
                let counts: [UInt32] = [0, 1, 10, 1000, 100000]
                var passed = 0
                for count in counts {
                    var expected: UInt64 = 42
                    for _ in 0..<count { expected = expected &* 1664525 &+ 1013904223 }
                    if runtime_probe(42, count) == expected { passed += 1 }
                }
                result = "Swift / C: \(passed)/\(counts.count)"
            }
            Text(result).monospaced()
        }.padding()
    }
}
