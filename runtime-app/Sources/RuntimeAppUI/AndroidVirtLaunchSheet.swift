import SwiftUI
import AndroidImageLibrary
import RuntimeDiskStore

@MainActor struct AndroidVirtLaunchSheet: View {
    @ObservedObject var model: RuntimeAppModel
    @Environment(\.dismiss) private var dismiss
    @State private var records: [AndroidImageRecord] = []
    @State private var boot: UUID?
    @State private var initBoot: UUID?
    @State private var system: UUID?
    @State private var vendor: UUID?
    @State private var data: UUID?
    @State private var memory: UInt32 = 1024
    @State private var vcpus: UInt32 = 1
    @State private var compatible = false
    @State private var preparing = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    var body: some View {
        NavigationStack {
            Form {
                Section("Development boot bundle") {
                    imagePicker("Boot", .boot, $boot, required: true)
                    imagePicker("Init boot", .initBoot, $initBoot, required: false)
                    imagePicker("System", .system, $system, required: true)
                    imagePicker("Vendor", .vendor, $vendor, required: false)
                    Picker("Writable data disk", selection: $data) {
                        Text("Choose disk").tag(UUID?.none)
                        ForEach(model.disks, id: \.id) { d in
                            Text("\(d.virtualBytes / 1073741824) GiB · \(d.id.uuidString.prefix(8))").tag(Optional(d.id))
                        }
                    }
                    Text("The generic ramdisk must be preassembled for QEMU ARM virt. Phone-specific vendor_boot and super images are not boot inputs here.")
                        .font(.caption).foregroundStyle(.secondary)
                }.disabled(preparing)
                Section("VM resources") {
                    Picker("Memory", selection: $memory) {
                        ForEach([UInt32(1024),1280,1536,1792,2048], id: \.self) { Text("\($0) MiB").tag($0) }
                    }
                    Stepper("vCPU: \(vcpus)", value: $vcpus, in: 1...2)
                }.disabled(preparing)
                Section("Compatibility") {
                    Toggle("These trusted images were built for QEMU ARM virt", isOn: $compatible)
                        .disabled(preparing)
                    Text("Read-only system/vendor · writable QCOW2 data · TCI · headless. Embedded Android signatures are not altered or bypassed. Boot is unverified.")
                        .font(.caption).foregroundStyle(.secondary)
                    if !model.linked { Label("Native QEMU adapter not linked", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    if let error { Text(error).foregroundStyle(.red) }
                    if preparing {
                        HStack {
                            ProgressView()
                            Text("Verifying and staging…")
                            Spacer()
                            Button("Cancel") { task?.cancel() }
                        }
                    }
                }
            }
            .navigationTitle("Android development VM")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.disabled(preparing) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Initialize") { start() }
                        .disabled(preparing || !model.canStartAndroid || !compatible || boot == nil || system == nil || data == nil)
                }
            }
        }
        .interactiveDismissDisabled(preparing)
        .task {
            do {
                if let catalog = model.imageCatalog { let list = try await catalog.list(); records = list.records }
            } catch { self.error = String(describing: error) }
        }
    }
    private func imagePicker(_ title: String, _ role: AndroidImageRole, _ value: Binding<UUID?>,
                             required: Bool) -> some View {
        Picker(title, selection: value) {
            Text(required ? "Choose image" : "None").tag(UUID?.none)
            ForEach(records.filter { $0.role == role }) { r in
                Text(r.originalName).tag(Optional(r.id))
            }
        }
    }
    private func start() {
        guard let boot, let system, let data, compatible else { return }
        let request = AndroidVirtRequest(boot: boot, initBoot: initBoot, system: system, vendor: vendor,
                                         data: data, memoryMiB: memory, vcpus: vcpus, compatibleDevelopmentBuild: compatible)
        preparing = true
        task = Task {
            defer { preparing = false; task = nil }
            if await model.startAndroid(request) { dismiss() }
            else { error = model.error ?? "Native runtime unavailable."; model.error = nil }
        }
    }
}
