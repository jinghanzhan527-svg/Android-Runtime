import SwiftUI
import Foundation

@main struct SimulatorProbeApp: App {
    var body: some Scene {
        WindowGroup { SimulatorProbeView() }
    }
}

struct SimulatorProbeView: View {
    @State private var report = "尚未測試"
    @State private var didAutoRun = false
    var body: some View {
        NavigationStack {
            List {
                Section("Runtime Engine Probe 0.0.14") {
                    Button("執行 Swift / C 測試") { runTest() }
                    Text(report)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                }
                Section("測試範圍") {
                    Text("iPad Simulator 原生啟動與 Swift/C 正確性測試，不包含 Android 系統。")
                }
            }
            .navigationTitle("Runtime Lab")
        }
        .onAppear {
            if !didAutoRun && CommandLine.arguments.contains("--self-test") {
                didAutoRun = true
                runTest()
            }
        }
    }
    private func runTest() {
        let checks = runInteropChecks()
        let text = "Interop: \(checks.passed)/\(checks.total)\n" + checks.report
        report = text
        do {
            let folder = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            try text.write(to: folder.appendingPathComponent("interop-results.txt"), atomically: true, encoding: .utf8)
        } catch {
            report += "\nReport write failed: \(error.localizedDescription)"
        }
    }
}
