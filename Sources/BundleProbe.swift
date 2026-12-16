import SwiftUI

@main struct BundleProbeApp: App {
    var body: some Scene {
        WindowGroup {
            BundleProbeView()
        }
    }
}
struct BundleProbeView: View {
    @State private var report = "尚未測試"
    var body: some View {
        NavigationStack {
            List {
                Section("Runtime Engine Probe 0.0.13") {
                    Button("執行 Swift / C 測試") {
                        let result = runInteropChecks()
                        report = "Swift / C: \(result.passed)/\(result.total)\n" + result.report
                    }
                    Text(report).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                }
                Section("測試範圍") {
                    Text("Swift 與 C 連結及 App 封裝驗證，非 Android 模擬器。")
                }
            }
            .navigationTitle("Runtime Lab")
        }
    }
}
