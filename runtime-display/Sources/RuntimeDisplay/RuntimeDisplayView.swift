import SwiftUI
import CoreGraphics
import Foundation
import CRuntimeDisplay
import Darwin

public enum RuntimeDisplayError: Error { case allocation, system(Int32), image }
/// Holds one frame mailbox. Future native display bridge must submit on
/// the QEMU owner thread while the borrowed surface bytes remain valid.
/// No surface is currently connected to this mailbox.
public final class RuntimeFrameMailbox: @unchecked Sendable {
    private let raw: OpaquePointer
    public init() throws {
        guard let m = rdf_create() else { throw RuntimeDisplayError.allocation }
        raw = m
    }
    deinit { rdf_destroy(raw) }

    public func testPattern() throws {
        let rc = rdf_test_pattern(raw)
        guard rc == 0 else { throw RuntimeDisplayError.system(rc) }
    }
    public func clear() throws {
        let rc = rdf_clear(raw)
        guard rc == 0 else { throw RuntimeDisplayError.system(rc) }
    }
    /// Copies the current frame. The producer may resize between sizing
    /// and copying, so retry a bounded number of times; never block UI indefinitely.
    public func latest(after sequence: UInt64) throws -> (sequence: UInt64, image: CGImage?)? {
        var meta = rdf_frame()
        var rc = rdf_read(raw, sequence, &meta, nil, 0)
        if rc == EAGAIN { return nil }
        if rc == 0 { return (meta.sequence, nil) }
        guard rc == ENOSPC else { throw RuntimeDisplayError.system(rc) }
        for _ in 0..<3 {
            var bytes = Data(count: meta.data_bytes)
            rc = bytes.withUnsafeMutableBytes { ptr in
                rdf_read(raw, sequence, &meta, ptr.bindMemory(to: UInt8.self).baseAddress, ptr.count)
            }
            if rc == EAGAIN { return nil }
            if rc == ENOSPC { continue }
            guard rc == 0 else { throw RuntimeDisplayError.system(rc) }
            if meta.data_bytes == 0 { return (meta.sequence, nil) }
            bytes.count = meta.data_bytes
            let info = CGBitmapInfo.byteOrder32Little.union(
                CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))
            guard let provider = CGDataProvider(data: bytes as CFData),
                  let image = CGImage(width: Int(meta.width), height: Int(meta.height),
                                      bitsPerComponent: 8, bitsPerPixel: 32,
                                      bytesPerRow: Int(meta.row_bytes),
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: info, provider: provider,
                                      decode: nil, shouldInterpolate: false,
                                      intent: .defaultIntent)
            else { throw RuntimeDisplayError.image }
            return (meta.sequence, image)
        }
        return nil
    }
}

@MainActor public struct RuntimeDisplayDiagnostics: View {
    @Environment(\.dismiss) private var dismiss
    @State private var image: CGImage?
    @State private var mailbox: RuntimeFrameMailbox?
    @State private var sequence: UInt64 = 0
    @State private var error: String?
    public init() {}
    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Label("Native guest display not connected", systemImage: "display")
                        .font(.headline)
                    if let image {
                        VStack(alignment: .leading, spacing: 8) {
                            Image(decorative: image, scale: 1).interpolation(.none).resizable()
                                .aspectRatio(contentMode: .fit)
                                .accessibilityLabel("Synthetic color-bar display test")
                            Text("Synthetic color bars · not Android output")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.1))
                            .aspectRatio(16.0/9.0, contentMode: .fit)
                            .overlay { Text("No frame").foregroundStyle(.secondary) }
                    }
                    Button("Render local test pattern") {
                        do {
                            let m: RuntimeFrameMailbox
                            if let mailbox { m = mailbox }
                            else { m = try RuntimeFrameMailbox(); mailbox = m }
                            try m.testPattern()
                            if let frame = try m.latest(after: sequence) {
                                sequence = frame.sequence; image = frame.image
                            }
                        } catch { self.error = String(describing: error) }
                    }.buttonStyle(.borderedProminent)
                    Button("Clear") {
                        do {
                            if let mailbox {
                                try mailbox.clear()
                                if let frame = try mailbox.latest(after: sequence) {
                                    sequence = frame.sequence; image = frame.image
                                }
                            }
                        } catch { self.error = String(describing: error) }
                    }.disabled(image == nil)
                    if let error { Text(error).foregroundStyle(.red) }
                }.padding(24)
            }
            .navigationTitle("Display diagnostics")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
