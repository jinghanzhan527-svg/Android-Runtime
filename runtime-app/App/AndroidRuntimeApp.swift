import SwiftUI
import RuntimeAppUI

@main @MainActor
struct AndroidRuntimeApp: App {
    // One shared model even if more than one window is opened.
    @StateObject private var model: RuntimeAppModel
    init() {
        let root = FileManager.default.urls(for: .applicationSupportDirectory,
                                           in: .userDomainMask)[0]
            .appendingPathComponent("AndroidRuntime", isDirectory: true)
        _model = StateObject(wrappedValue: RuntimeAppModel(root: root,
                                                           backend: runtime_app_backend()))
    }
    var body: some Scene {
        WindowGroup { RuntimeRootView(model: model) }
    }
}
