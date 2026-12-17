import SwiftUI
import UniformTypeIdentifiers
import RuntimeVMConfig
import RuntimeDiskStore
import RuntimeVMLifecycle
import RuntimeDiagnostics
import AndroidImageLibrary
import RuntimeDisplay

@MainActor public struct RuntimeRootView: View {
    @ObservedObject private var model: RuntimeAppModel
    @State private var newProfile = false
    @State private var editProfile: VMProfile?
    @State private var confirmLaunch = false
    @State private var confirmForce = false
    @State private var newDisk = false
    @State private var showImages = false
    @State private var showAndroidBoot = false
    @State private var showDisplay = false
    @State private var confirmDeviceProbe = false

    public init(model: RuntimeAppModel) {
        self.model = model
    }

    public var body: some View {
        NavigationSplitView {
            List(selection: $model.selected) {
                Section("Virtual machines") {
                    if model.profiles.isEmpty {
                        Text("No virtual machines").foregroundStyle(.secondary)
                    }
                    ForEach(model.profiles) { p in
                        NavigationLink(value: p.id) {
                            Label(p.name, systemImage: "cpu")
                                .lineLimit(1)
                        }
                    }
                }
                Section("Android") {
                    Button { showImages = true } label: {
                        Label("Android images", systemImage: "shippingbox")
                    }.disabled(model.imageCatalog == nil)
                    Button { showAndroidBoot = true } label: {
                        Label("Android development VM", systemImage: "cpu")
                    }.disabled(model.imageCatalog == nil || model.busy)
                    if model.imageCatalog == nil {
                        Text("Image library unavailable").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if model.deviceProbeURL != nil {
                    Section("Device test") {
                        Button { confirmDeviceProbe = true } label: {
                            Label("ARM64 self-test", systemImage: "checkmark.shield")
                        }.disabled(!model.canStartProbe)
                    }
                }
                Section("Display") {
                    Button { showDisplay = true } label: {
                        Label("Display diagnostics", systemImage: "display")
                    }
                }
                Section("Storage") {
                    ForEach(model.disks, id: \.id) { d in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("QCOW2 · \(d.virtualBytes / (1024*1024)) MiB")
                                .font(.subheadline.weight(.medium))
                            Text(d.id.uuidString.prefix(8)).font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button { newDisk = true } label: {
                        Label("Create virtual disk", systemImage: "externaldrive.badge.plus")
                    }.disabled(!model.available || model.busy)
                }
            }
            .navigationTitle("Runtime")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { newProfile = true } label: {
                        Label("New VM", systemImage: "plus")
                    }.disabled(!model.available || model.busy)
                }
            }
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if !model.linked {
                        notice("QEMU not linked",
                               "Configuration and storage are available. VM execution requires the native TCI adapter.",
                               icon: "link.badge.plus", tint: .orange)
                    }
                    if model.catalogWarnings > 0 {
                        notice("Catalog warning", "\(model.catalogWarnings) invalid or unreadable entries were skipped.",
                               icon: "exclamationmark.triangle", tint: .orange)
                    }
                    if let p = model.current {
                        profile(p)
                    } else {
                        ContentUnavailableView("Create a virtual machine",
                            systemImage: "cpu", description: Text("Choose an existing profile or import a test ARM64 boot image."))
                    }
                    if model.usedProcess || model.vm != nil { runtime }
                }
                .padding(24)
                .frame(maxWidth: 920)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .navigationTitle(model.current?.name ?? "Virtual machine")
        }
        .task { await model.refresh() }
        .sheet(isPresented: $newProfile) { NewProfileSheet(model: model) }
        .sheet(item: $editProfile) { profile in EditProfileSheet(model: model, profile: profile) }
        .sheet(isPresented: $newDisk) { NewDiskSheet(model: model) }
        .sheet(isPresented: $showImages) {
            if let catalog = model.imageCatalog { AndroidImageLibraryView(catalog: catalog) }
        }
        .sheet(isPresented: $showAndroidBoot) { AndroidVirtLaunchSheet(model: model) }
        .sheet(isPresented: $showDisplay) { RuntimeDisplayDiagnostics() }
        .alert("Start virtual machine?", isPresented: $confirmLaunch) {
            Button("Cancel", role: .cancel) {}
            Button("Initialize VM") { Task { await model.start() } }
        } message: {
            Text("Use trusted boot assets only. This experimental in-process runtime can terminate the app if QEMU fails. Only one launch is allowed per app process.")
        }
        .alert("Run physical-device self-test?", isPresented: $confirmDeviceProbe) {
            Button("Cancel", role: .cancel) {}
            Button("Initialize test") { Task { await model.startDeviceProbe() } }
        } message: {
            Text("Runs a tiny bundled ARM64 program, not Android. Resume when paused. Experimental QEMU may terminate the app; only one VM launch is allowed per app process.")
        }
        .alert("Force stop?", isPresented: $confirmForce) {
            Button("Cancel", role: .cancel) {}
            Button("Force stop", role: .destructive) { model.request(.forceStop) }
        } message: { Text("The guest may lose unsaved data. Use normal shutdown whenever possible.") }
        .alert("Runtime error", isPresented: Binding(get: { model.error != nil },
                                                     set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) { model.error = nil }
        } message: { Text(model.error ?? "") }
    }

    private func notice(_ title: String, _ message: String, icon: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(message).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
        }.padding(16).background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    private func profile(_ p: VMProfile) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(p.boot == .bareMetalELF ? "ARM64 bare metal" : "Linux initramfs")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(p.name).font(.largeTitle.bold())
                }
                Spacer()
                Button("Edit") { editProfile = p }.disabled(model.busy || model.usedProcess)
            }
            HStack(spacing: 12) {
                metric("CPU", "Cortex-A57", icon: "cpu")
                metric("vCPU", "\(p.vcpus)", icon: "square.stack.3d.up")
                metric("Memory", "\(p.memoryMiB) MiB", icon: "memorychip")
            }
            Label(p.diskID == nil ? "No virtual disk attached" : "QCOW2 disk attached",
                  systemImage: "externaldrive").font(.subheadline)
            Text("TCI interpreter · No virtual graphics or network").font(.caption).foregroundStyle(.secondary)
            Button { confirmLaunch = true } label: {
                Label(model.busy ? "Preparing…" : "Initialize VM", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!model.canStart)
            if model.usedProcess {
                Text("A fresh app process is required before another launch.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func metric(_ label: String, _ value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon).foregroundStyle(.tint)
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).lineLimit(1).minimumScaleFactor(0.6)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(12).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var runtime: some View {
        VStack(alignment: .leading, spacing: 16) {
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("VM control").font(.title2.bold())
                    Text(model.activeName).foregroundStyle(.secondary)
                }
                Spacer()
                Label(stateName(model.vm?.state), systemImage: "circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(stateColor(model.vm?.state))
            }
            HStack {
                Button { model.request(.resume) } label: { Label("Resume", systemImage: "play.fill") }
                    .disabled(!model.canResume)
                Button { model.request(.pause) } label: { Label("Pause", systemImage: "pause.fill") }
                    .disabled(!model.canPause)
                Button { model.request(.shutdown) } label: { Label("Shutdown", systemImage: "power") }
                    .disabled(!model.canPause)
                Button(role: .destructive) { confirmForce = true } label: { Label("Force", systemImage: "stop.fill") }
                    .disabled(!model.canForce)
            }.buttonStyle(.bordered).controlSize(.regular)
                .labelStyle(.iconOnly)
                .accessibilityElement(children: .contain)
            if model.builtInProbe {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Physical-device ARM64 self-test").font(.headline)
                    Text(model.probeOutcome).textSelection(.enabled)
                    ShareLink(item: "Android Runtime device self-test: " + model.probeOutcome)
                    Text("This test is not an Android boot.").font(.caption).foregroundStyle(.secondary)
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                  .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
            if let vm = model.vm, vm.lastError != 0 {
                notice("Runtime reported an error", "Code \(vm.lastError) · Exit \(vm.exitStatus)",
                       icon: "exclamationmark.triangle", tint: .red)
            }
            if let d = model.diagnostic {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Boot evidence").font(.headline)
                    stage("ARM64 probe", d.evidence.contains(.arm64), d.evidence.contains(.arm64Failed))
                    stage("Linux userspace", d.evidence.contains(.linuxUserspace), d.evidence.contains(.linuxFailed))
                    stage("Virtual disk write", d.evidence.contains(.diskWrite), d.evidence.contains(.diskFailed))
                    stage("Android guest marker", d.evidence.contains(.androidMarker), false)
                    if d.evidence.contains(.kernelPanic) {
                        Label("Kernel panic reported by guest", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    }
                }
                if d.ioError != 0 {
                    notice("Serial read error", "Code \(d.ioError)", icon: "exclamationmark.triangle", tint: .orange)
                }
                if d.sizeWarning {
                    notice("Large serial log", "The file has reached 64 MiB. Disk usage is not automatically capped.",
                           icon: "externaldrive.badge.exclamationmark", tint: .orange)
                }
                HStack {
                    Text("Serial console").font(.headline)
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: d.fileBytes), countStyle: .file))
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        if d.lines.isEmpty { Text("Waiting for guest output…").foregroundStyle(.secondary) }
                        ForEach(d.lines) { line in
                            Text(verbatim: line.text + (line.truncated ? " [truncated]" : "") + (line.partial ? " [partial]" : ""))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.font(.system(.caption, design: .monospaced)).padding(12)
                }.frame(minHeight: 180, idealHeight: 260, maxHeight: 300)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                if d.droppedLines > 0 { Text("\(d.droppedLines) older lines not shown").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private func stage(_ title: String, _ seen: Bool, _ failed: Bool) -> some View {
        HStack {
            Image(systemName: failed ? "exclamationmark.circle.fill" : seen ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(failed ? Color.red : seen ? Color.green : Color.secondary)
            Text(title)
            Spacer()
            Text(failed ? "Failure marker" : seen ? "Marker observed" : "Not observed")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private func stateName(_ state: VMLifecycleState?) -> String {
        switch state {
        case .idle?: return "Idle"; case .starting?: return "Initializing"
        case .paused?: return "Paused"; case .running?: return "Running"
        case .pausing?: return "Pausing"; case .resuming?: return "Resuming"
        case .shutdownPending?: return "Shutdown requested"
        case .forcePending?: return "Force requested"; case .stopping?: return "Stopping"
        case .cleaning?: return "Cleaning up"; case .stopped?: return "Stopped"
        case .failed?: return "Failed"; case nil: return "Not started"
        }
    }
    private func stateColor(_ state: VMLifecycleState?) -> Color {
        switch state { case .running?: return .green; case .failed?: return .red
        case .paused?, .shutdownPending?: return .orange; default: return .secondary }
    }
}

@MainActor private struct NewProfileSheet: View {
    @ObservedObject var model: RuntimeAppModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ProfileDraft()
    @State private var picker = false
    @State private var wantsInitramfs = false
    @State private var saving = false
    @State private var localError: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("Configuration") {
                    TextField("Name", text: $draft.name)
                    Picker("Boot mode", selection: $draft.linux) {
                        Text("Linux initramfs").tag(true)
                        Text("ARM64 ELF").tag(false)
                    }.onChange(of: draft.linux) { _, linux in
                        draft.kernel = nil; draft.initramfs = nil; draft.diskID = nil
                        draft.memoryMiB = linux ? 512 : 128
                    }
                    Picker("Memory", selection: $draft.memoryMiB) {
                        ForEach(draft.linux ? [UInt32(256),512,768,1024,2048] : [UInt32(128),256,512], id: \.self) {
                            Text("\($0) MiB").tag($0)
                        }
                    }
                    Stepper("vCPU: \(draft.vcpus)", value: $draft.vcpus, in: 1...4)
                }
                Section("Boot assets") {
                    Button(draft.kernel?.lastPathComponent ?? (draft.linux ? "Select ARM64 Image" : "Select ARM64 ELF")) {
                        wantsInitramfs = false; picker = true
                    }
                    if draft.linux {
                        Button(draft.initramfs?.lastPathComponent ?? "Select initramfs (.cpio.gz)") {
                            wantsInitramfs = true; picker = true
                        }
                        Picker("Virtual disk", selection: $draft.diskID) {
                            Text("None").tag(UUID?.none)
                            ForEach(model.disks, id: \.id) { disk in
                                Text("\(disk.virtualBytes / 1073741824) GiB · \(disk.id.uuidString.prefix(8))").tag(Optional(disk.id))
                            }
                        }
                    }
                    Text("Import only trusted boot test assets. Android system images require additional integration.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let localError { Text(localError).foregroundStyle(.red) }
                }
            }.disabled(saving)
                .navigationTitle("New virtual machine")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(saving ? "Importing…" : "Create") {
                            saving = true
                            Task {
                                if await model.create(draft) { dismiss() }
                                else { localError = model.error; model.error = nil }
                                saving = false
                            }
                        }.disabled(saving || draft.kernel == nil || (draft.linux && draft.initramfs == nil))
                    }
                }
        }.interactiveDismissDisabled(saving)
        .fileImporter(isPresented: $picker, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
            do {
                guard let url = try result.get().first else { return }
                if wantsInitramfs { draft.initramfs = url } else { draft.kernel = url }
            } catch { localError = String(describing: error) }
        }
    }
}
@MainActor private struct EditProfileSheet: View {
    @ObservedObject var model: RuntimeAppModel
    @Environment(\.dismiss) private var dismiss
    @State var profile: VMProfile
    @State private var saving = false
    @State private var localError: String?
    init(model: RuntimeAppModel, profile: VMProfile) {
        self.model = model
        _profile = State(initialValue: profile)
    }
    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $profile.name)
                Stepper("vCPU: \(profile.vcpus)", value: $profile.vcpus, in: 1...4)
                Picker("Memory", selection: $profile.memoryMiB) {
                    let sizes = profile.boot == .bareMetalELF ? [UInt32(128),256,512] : [UInt32(256),512,768,1024,2048]
                    ForEach(Array(Set(sizes + [profile.memoryMiB])).sorted(), id: \.self) { Text("\($0) MiB").tag($0) }
                }
                if profile.boot == .linuxInitramfs {
                    Picker("Virtual disk", selection: $profile.diskID) {
                        Text("None").tag(UUID?.none)
                        ForEach(model.disks, id: \.id) { d in
                            Text("\(d.virtualBytes / 1073741824) GiB · \(d.id.uuidString.prefix(8))").tag(Optional(d.id))
                        }
                    }
                }
                if let localError { Text(localError).foregroundStyle(.red) }
            }.disabled(saving)
            .navigationTitle("Edit virtual machine")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        Task {
                            if await model.edit(profile) { dismiss() }
                            else { localError = model.error; model.error = nil }
                            saving = false
                        }
                    }.disabled(saving)
                }
            }
        }.interactiveDismissDisabled(saving)
    }
}
@MainActor private struct NewDiskSheet: View {
    @ObservedObject var model: RuntimeAppModel
    @Environment(\.dismiss) private var dismiss
    @State private var capacity = 4
    @State private var saving = false
    @State private var localError: String?
    var body: some View {
        NavigationStack {
            Form {
                Picker("Virtual capacity", selection: $capacity) {
                    ForEach([1,4,8,16,32], id: \.self) { Text("\($0) GiB").tag($0) }
                }
                Text("QCOW2 · Allocates space as guest data is written.")
                    .font(.caption).foregroundStyle(.secondary)
                if let localError { Text(localError).foregroundStyle(.red) }
            }.disabled(saving)
            .navigationTitle("New virtual disk")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        saving = true
                        Task {
                            await model.createDisk(gib: capacity)
                            if let error = model.error { localError = error; model.error = nil }
                            else { dismiss() }
                            saving = false
                        }
                    }.disabled(saving)
                }
            }
        }.interactiveDismissDisabled(saving)
    }
}

