import Foundation
import CryptoKit
import SwiftUI
import RuntimeVMConfig
import RuntimeDiskStore
import RuntimeVMLifecycle
import RuntimeDiagnostics
import AndroidImageLibrary

@MainActor private enum ProcessLaunchGate {
    static var reserved = false
}

@MainActor public final class RuntimeAppModel: ObservableObject {
    @Published private(set) var profiles: [VMProfile] = []
    @Published private(set) var disks: [DiskInfo] = []
    @Published var selected: UUID?
    @Published private(set) var busy = false
    @Published private(set) var usedProcess = false
    @Published private(set) var vm: VMStatus?
    @Published private(set) var diagnostic: VMDiagnosticSnapshot?
    @Published private(set) var activeName = ""
    @Published private(set) var builtInProbe = false
    @Published var error: String?
    @Published private(set) var catalogWarnings = 0
    private let backend: NativeVMBackend?
    private let root: URL
    private let workspace: RuntimeWorkspace?
    let imageCatalog: AndroidImageCatalog?
    private var session: RuntimeVMSession?
    private var polling: Task<Void, Never>?
    public init(root: URL, backend: NativeVMBackend?) {
        self.backend = backend; self.root = root
        imageCatalog = try? AndroidImageCatalog(root: root.appendingPathComponent("AndroidImages", isDirectory: true))
        do { workspace = try RuntimeWorkspace(root: root) }
        catch { workspace = nil; self.error = String(describing: error) }
    }
    var current: VMProfile? { profiles.first { $0.id == selected } }
    var linked: Bool { backend != nil }
    var available: Bool { workspace != nil }
    var canStartAndroid: Bool { available && linked && imageCatalog != nil && !busy && !usedProcess && !ProcessLaunchGate.reserved }
    var canStart: Bool { available && linked && !busy && !usedProcess && !ProcessLaunchGate.reserved && current != nil }
    var deviceProbeURL: URL? {
        #if os(iOS) && arch(arm64) && !targetEnvironment(simulator)
        return Bundle.main.url(forResource: "validation-exit", withExtension: "elf")
        #else
        return nil
        #endif
    }
    var canStartProbe: Bool {
        available && linked && deviceProbeURL != nil && !busy && !usedProcess && !ProcessLaunchGate.reserved
    }
    var probeOutcome: String {
        guard builtInProbe, let vm else { return "Not started" }
        if case .failed = vm.state { return "Failed: native VM error \(vm.lastError)" }
        guard let d = diagnostic else { return "Waiting for native VM evidence" }
        if d.ioError != 0 { return "Failed: serial I/O error \(d.ioError)" }
        if d.evidence.contains(.arm64Failed) || d.evidence.contains(.kernelPanic) {
            return "Failed: guest reported failure"
        }
        if case .stopped = d.vm.state, d.finished {
            if d.vm.exitStatus == 0 && d.vm.lastError == 0 && !d.vm.forced &&
               d.evidence.contains(.arm64) && d.discontinuities == 0 {
                return "PASS: ARM64 arithmetic marker and clean guest shutdown"
            }
            return "Failed: clean shutdown or guest marker not verified"
        }
        return "In progress — resume when paused"
    }
    var canPause: Bool { if case .running? = vm?.state { return true }; return false }
    var canResume: Bool { if case .paused? = vm?.state { return true }; return false }
    var canForce: Bool {
        switch vm?.state {
        case .paused?, .running?, .shutdownPending?: return true
        default: return false
        }
    }
    func refresh() async {
        guard let workspace else { return }
        do {
            let result = try await workspace.catalog()
            profiles = result.0; disks = result.1; catalogWarnings = result.2
            if !profiles.contains(where: {$0.id == selected}) { selected = profiles.first?.id }
        } catch { self.error = String(describing: error) }
    }
    func createDisk(gib: Int) async {
        guard let workspace, !busy else { return }
        busy = true; defer { busy = false }
        do { _ = try await workspace.createDisk(gib: gib); await refresh() }
        catch { self.error = String(describing: error) }
    }
    func create(_ draft: ProfileDraft) async -> Bool {
        guard let workspace, !busy else { return false }
        busy = true; defer { busy = false }
        do {
            let p = try await workspace.createProfile(draft)
            await refresh(); selected = p.id; return true
        } catch { self.error = String(describing: error); return false }
    }
    func edit(_ profile: VMProfile) async -> Bool {
        guard let workspace, !busy, !usedProcess else { return false }
        busy = true; defer { busy = false }
        do {
            let p = try await workspace.update(profile)
            await refresh(); selected = p.id; return true
        } catch { self.error = String(describing: error); return false }
    }
    func start() async {
        guard canStart, let workspace, let backend, let p = current else { return }
        ProcessLaunchGate.reserved = true
        busy = true
        defer {
            busy = false
            if !usedProcess { ProcessLaunchGate.reserved = false }
        }
        do {
            guard let executable = Bundle.main.executableURL else { throw WorkspaceError.unavailableExecutable }
            let launch = try await workspace.prepare(p, executable: executable)
            try launchNative(launch, name: p.name, backend: backend)
        } catch { self.error = String(describing: error) }
    }
    // Uses the same process-wide reservation as user VMs. Never auto-start.
    func startDeviceProbe() async {
        guard canStartProbe, let url = deviceProbeURL, let backend else { return }
        ProcessLaunchGate.reserved = true
        busy = true
        defer {
            busy = false
            if !usedProcess { ProcessLaunchGate.reserved = false }
        }
        do {
            // Only the original bundled guest; no external payload, disk, or network.
            let data = try Data(contentsOf: url)
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard data.count < 8192,
                  digest == "043bfebd722d17be58d2036bc82fabf3eeb261c3bc46cfc59143fcf467f9903b" else {
                throw WorkspaceError.invalidAsset
            }
            guard let executable = Bundle.main.executableURL else { throw WorkspaceError.unavailableExecutable }
            let base = root.appendingPathComponent("DeviceProbe", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            let assets = base.appendingPathComponent("assets", isDirectory: true)
            let disks = try RuntimeDiskStore(directoryURL: base.appendingPathComponent("disks"))
            let planner = try RuntimeVMPlanner(bootAssets: assets,
                serialLogs: base.appendingPathComponent("logs"), disks: disks)
            let id = UUID()
            try data.write(to: assets.appendingPathComponent(id.uuidString.lowercased() + ".elf"), options: .atomic)
            var profile = VMProfile(name: "Device ARM64 self-test", boot: .bareMetalELF, kernelID: id)
            profile.memoryMiB = 128
            profile.vcpus = 1
            let launch = try await planner.prepare(profile, executable: executable)
            try Task.checkCancellation()
            try launchNative(launch, name: profile.name, backend: backend)
            builtInProbe = true
        } catch { self.error = String(describing: error) }
    }
    func startAndroid(_ request: AndroidVirtRequest) async -> Bool {
        guard canStartAndroid, let workspace, let backend, let imageCatalog else { return false }
        ProcessLaunchGate.reserved = true
        busy = true
        defer {
            busy = false
            if !usedProcess { ProcessLaunchGate.reserved = false }
        }
        do {
            guard let executable = Bundle.main.executableURL else { throw WorkspaceError.unavailableExecutable }
            let data = try await workspace.acquireAndroidData(request.data)
            let launch = try await imageCatalog.prepareVirt(request, executable: executable,
                stageRoot: root.appendingPathComponent("AndroidRuns"), logRoot: root.appendingPathComponent("SerialLogs"),
                data: data)
            try Task.checkCancellation()
            try launchNative(launch, name: "Android development VM", backend: backend)
            return true
        } catch {
            self.error = String(describing: error); return false
        }
    }
    private func launchNative(_ launch: any RuntimeLaunchArguments, name: String, backend: NativeVMBackend) throws {
        let newSession = try RuntimeVMSession()
        let diagnostics = try RuntimeDiagnostics(launch: launch)
        try newSession.start(launch, backend: backend)
        usedProcess = true; activeName = name
        session = newSession; vm = newSession.status; diagnostic = nil
        polling = Task { [weak self, newSession, diagnostics] in
            while !Task.isCancelled {
                do {
                    let result = try await diagnostics.poll(session: newSession)
                    self?.diagnostic = result; self?.vm = result.vm
                    switch result.vm.state {
                    case .stopped, .failed:
                        if result.finished || result.ioError != 0 { return }
                    default: break
                    }
                } catch {
                    self?.vm = newSession.status
                    switch newSession.status.state {
                    case .stopped, .failed: return
                    default: self?.error = String(describing: error)
                    }
                }
                // Bounded poll avoids an unbounded main-thread loop.
                try? await Task.sleep(nanoseconds: 250_000_000)
                if self == nil { return }
            }
        }
    }
    func request(_ command: VMControl) {
        guard let session else { return }
        do { try session.request(command); vm = session.status }
        catch { self.error = String(describing: error) }
    }
}

