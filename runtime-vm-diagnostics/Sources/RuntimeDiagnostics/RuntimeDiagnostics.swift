import Foundation
import CRuntimeDiagnostics
import RuntimeVMConfig
import RuntimeVMLifecycle

public struct BootEvidence: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let arm64 = Self(rawValue: UInt32(RLOG_ARM64_OK))
    public static let arm64Failed = Self(rawValue: UInt32(RLOG_ARM64_FAIL))
    public static let linuxUserspace = Self(rawValue: UInt32(RLOG_LINUX_OK))
    public static let linuxFailed = Self(rawValue: UInt32(RLOG_LINUX_FAIL))
    public static let diskWrite = Self(rawValue: UInt32(RLOG_DISK_OK))
    public static let diskFailed = Self(rawValue: UInt32(RLOG_DISK_FAIL))
    public static let androidMarker = Self(rawValue: UInt32(RLOG_ANDROID_MARKER))
    public static let kernelPanic = Self(rawValue: UInt32(RLOG_KERNEL_PANIC))
}
public struct VMLogLine: Identifiable, Sendable {
    public let id: UInt64
    public let generation: UInt64
    public let text: String
    public let truncated: Bool
    public let partial: Bool
}
public struct VMDiagnosticSnapshot: Sendable {
    public let vm: VMStatus
    public let evidence: BootEvidence
    public let lines: [VMLogLine]
    public let generation: UInt64
    public let bytesRead: UInt64
    public let fileBytes: UInt64
    public let droppedLines: UInt64
    public let discontinuities: UInt64
    public let ioError: Int32
    public let backlog: Bool
    public let finished: Bool
    public let sizeWarning: Bool
}
public enum VMDiagnosticsError: Error { case allocation, record(Int32) }

/// Actor-confined reader. Does not retain VMPreparedLaunch or its disk lease.
/// The app may poll at 250ms intervals and immediately while backlog exists.
public actor RuntimeDiagnostics {
    private let reader: OpaquePointer
    public init(launch: any RuntimeLaunchArguments) throws {
        guard let r = launch.serialURL.path.withCString({ rlog_create($0) })
        else { throw VMDiagnosticsError.allocation }
        reader = r
    }
    deinit { rlog_destroy(reader) }

    // Serial data is untrusted. Decode invalid UTF-8 with replacement and
    // visibly replace control/format scalars (incl. escape and bidi controls).
    private func safeText(_ bytes: [UInt8], count: Int) -> String {
        let decoded = String(decoding: bytes.prefix(count), as: UTF8.self)
        var output = String.UnicodeScalarView()
        for scalar in decoded.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .format:
                if scalar.value == 9 { output.append(" ") }
                else { output.append("\u{FFFD}") }
            default: output.append(scalar)
            }
        }
        return String(output)
    }

    public func poll(session: RuntimeVMSession) throws -> VMDiagnosticSnapshot {
        let vm = session.status
        let terminal: Bool
        switch vm.state {
        case .stopped, .failed: terminal = true
        default: terminal = false
        }
        _ = rlog_poll(reader, terminal ? 1 : 0)
        let s = rlog_read(reader)
        var lines: [VMLogLine] = []
        lines.reserveCapacity(Int(s.count))
        var buffer = [UInt8](repeating: 0, count: Int(RLOG_LINE_CAP))
        for i in 0..<Int(s.count) {
            var meta = rlog_record()
            let rc = buffer.withUnsafeMutableBufferPointer {
                rlog_copy(reader, i, &meta, $0.baseAddress, $0.count)
            }
            guard rc == 0 else { throw VMDiagnosticsError.record(rc) }
            lines.append(VMLogLine(
                id: meta.sequence, generation: meta.generation,
                text: safeText(buffer, count: Int(meta.length)),
                truncated: meta.flags & UInt32(RLOG_TRUNCATED) != 0,
                partial: meta.flags & UInt32(RLOG_PARTIAL) != 0))
        }
        return VMDiagnosticSnapshot(vm: vm,
            evidence: BootEvidence(rawValue: s.markers), lines: lines,
            generation: s.generation, bytesRead: s.offset, fileBytes: s.observed_size,
            droppedLines: s.dropped, discontinuities: s.discontinuities,
            ioError: s.io_error, backlog: s.backlog != 0, finished: s.finished != 0,
            sizeWarning: s.size_warning != 0)
    }
}
