#if DEBUG
import SwiftUI
import Foundation
import RuntimeVMConfig
import RuntimeDiskStore
import RuntimeVMLifecycle
import RuntimeDiagnostics

/// Validation-only view, reachable only from a dedicated debug build flag.
/// Never executes on a normal App launch or physical device build.
@MainActor public struct RuntimeValidationView: View {
    private let mode: String
    private let backend: NativeVMBackend?
    @State private var status = "Waiting"
    @State private var begun = false
    public init(mode: String, backend: NativeVMBackend?) { self.mode = mode; self.backend = backend }
    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Runtime validation").font(.title.bold())
            Text(mode).font(.headline)
            Text(status).textSelection(.enabled)
        }.padding(24).task {
            guard !begun else { return }; begun = true
            await run()
        }
    }

    private struct Failure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }
    private func require(_ ok: Bool, _ reason: String) throws {
        if !ok { throw Failure(reason) }
    }
    private func wait(_ session: RuntimeVMSession, _ reader: RuntimeDiagnostics,
                      seconds: Int, condition: (VMDiagnosticSnapshot) -> Bool) async throws -> VMDiagnosticSnapshot {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(seconds)
        while clock.now < deadline {
            let s = try await reader.poll(session: session)
            if condition(s) { return s }
            if case .failed = s.vm.state { throw Failure("VM failed: \(s.vm.lastError)") }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw Failure("Timed out waiting for VM or serial event")
    }
    private func run() async {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let report = documents.appendingPathComponent("validation-\(mode).txt")
        var events: [String] = []
        func note(_ text: String) { events.append(text); status = text }
        do {
            #if targetEnvironment(simulator) && arch(x86_64)
            try require(["hold", "exit", "linux"].contains(mode), "Invalid validation mode")
            guard let backend, let executable = Bundle.main.executableURL else { throw Failure("Native backend missing") }
            let base = documents.appendingPathComponent("Validation-" + UUID().uuidString, isDirectory: true)
            let assets = base.appendingPathComponent("assets")
            let disks = try RuntimeDiskStore(directoryURL: base.appendingPathComponent("disks"))
            let planner = try RuntimeVMPlanner(bootAssets: assets, serialLogs: base.appendingPathComponent("logs"), disks: disks)
            let kernelID = UUID()
            let linux = mode == "linux"
            let kernelName = linux ? "linux.Image" : "validation-" + mode + ".elf"
            guard let kernel = Bundle.main.url(forResource: kernelName, withExtension: nil) else { throw Failure("Fixture missing") }
            try FileManager.default.copyItem(at: kernel, to: assets.appendingPathComponent(kernelID.uuidString.lowercased() + (linux ? ".Image" : ".elf")))
            var initramfsID: UUID?
            if linux {
                let id = UUID(); initramfsID = id
                guard let initrd = Bundle.main.url(forResource: "linux-initramfs.cpio.gz", withExtension: nil) else { throw Failure("Linux initramfs missing") }
                try FileManager.default.copyItem(at: initrd, to: assets.appendingPathComponent(id.uuidString.lowercased() + ".cpio.gz"))
            }
            let profile = VMProfile(name: "Validation", boot: linux ? .linuxInitramfs : .bareMetalELF,
                                    kernelID: kernelID, initramfsID: initramfsID)
            let launch = try await planner.prepare(profile, executable: executable)
            let session = try RuntimeVMSession()
            let reader = try RuntimeDiagnostics(launch: launch)
            try session.start(launch, backend: backend)
            _ = try await wait(session, reader, seconds: 90) { if case .paused = $0.vm.state { return true }; return false }
            note("PASS: native initialization paused")
            try session.request(.resume)
            if mode == "hold" {
                _ = try await wait(session, reader, seconds: 20) { $0.evidence.contains(.arm64) }
                note("PASS: guest UART arithmetic marker")
                try session.request(.pause)
                _ = try await wait(session, reader, seconds: 10) { if case .paused = $0.vm.state { return true }; return false }
                note("PASS: native pause")
                try session.request(.resume)
                _ = try await wait(session, reader, seconds: 10) { if case .running = $0.vm.state { return true }; return false }
                note("PASS: native resume")
                try session.request(.forceStop)
            }
            let final = try await wait(session, reader, seconds: linux ? 120 : 30) {
                if case .stopped = $0.vm.state { return $0.finished }; return false
            }
            try require(final.vm.exitStatus == 0 && final.vm.lastError == 0 && final.ioError == 0, "VM cleanup or serial failure")
            try require(final.vm.forced == (mode == "hold"), "Unexpected shutdown type")
            try require(final.evidence.contains(linux ? .linuxUserspace : .arm64), "Required guest marker absent")
            try require(!final.evidence.contains(.arm64Failed) && !final.evidence.contains(.linuxFailed) &&
                        !final.evidence.contains(.kernelPanic), "Guest failure marker")
            let log = try Data(contentsOf: launch.serialURL)
            try log.write(to: documents.appendingPathComponent("validation-\(mode)-serial.txt"), options: .atomic)
            note("PASS: native cleanup and serial drain")
            note("RESULT=0")
            #else
            throw Failure("Validation only supports x86_64 simulator")
            #endif
        } catch {
            note("FAIL: \(error)")
            note("RESULT=1")
        }
        do { try (events.joined(separator: "\n") + "\n").write(to: report, atomically: true, encoding: .utf8) }
        catch { status = "Report write failed: \(error)" }
    }
}
#endif
