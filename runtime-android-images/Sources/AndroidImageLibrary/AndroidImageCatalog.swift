import Foundation
import CryptoKit
import CAndroidImage
import Darwin

public enum AndroidImageRole: UInt32, CaseIterable, Codable, Identifiable, Sendable {
    case boot = 1, initBoot, vendorBoot, system, vendor, product, systemExt, superPartition, vbmeta
    public var id: UInt32 { rawValue }
    public var label: String {
        switch self {
        case .boot: return "boot"
        case .initBoot: return "init_boot"
        case .vendorBoot: return "vendor_boot"
        case .system: return "system"
        case .vendor: return "vendor"
        case .product: return "product"
        case .systemExt: return "system_ext"
        case .superPartition: return "super"
        case .vbmeta: return "vbmeta"
        }
    }
}
public enum AndroidImageFormat: UInt32, Codable, Sendable {
    case boot = 1, vendorBoot, sparse, ext4, erofs, vbmeta
    public var label: String {
        switch self {
        case .boot: return "Android boot header"
        case .vendorBoot: return "Vendor boot header"
        case .sparse: return "Android sparse image"
        case .ext4: return "ext4 magic"
        case .erofs: return "EROFS magic"
        case .vbmeta: return "AVB metadata"
        }
    }
}
public struct AndroidImageRecord: Codable, Identifiable, Sendable {
    public let schema: UInt32
    public let id: UUID
    public let role: AndroidImageRole
    public let format: AndroidImageFormat
    public let originalName: String
    public let imported: Date
    public let sha256: String
    public let fileBytes: UInt64
    public let logicalBytes: UInt64
    public let version: UInt32
    public let blockSize: UInt32
    public let chunkCount: UInt32
    public let kernelBytes: UInt64
    public let ramdiskBytes: UInt64
    public let dtbBytes: UInt64
    public let checksumPresent: Bool
    public let signaturePresent: Bool
}
public enum AndroidImageError: LocalizedError {
    case system(Int32), invalidRecord, changed, tooLarge
    public var errorDescription: String? {
        switch self {
        case .system(let code): return "Unsupported or invalid image (code \(code))."
        case .invalidRecord: return "Image catalog metadata is invalid."
        case .changed: return "The stored image does not match its recorded digest or size."
        case .tooLarge: return "Image exceeds the 32 GiB import limit."
        }
    }
}

/// Private immutable objects; no automatic mounting, attachment or boot.
public actor AndroidImageCatalog {
    private let root: URL
    private let limit: UInt64 = 32 * 1024 * 1024 * 1024

    public init(root: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let attrs = try FileManager.default.attributesOfItem(atPath: root.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory else { throw AndroidImageError.invalidRecord }
        self.root = root
    }
    private func directory(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
    }
    private func openRegular(_ url: URL) throws -> (FileHandle, UInt64) {
        guard url.isFileURL else { throw AndroidImageError.invalidRecord }
        let fd = url.path.withCString { open($0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK) }
        guard fd >= 0 else { throw AndroidImageError.system(errno) }
        var st = stat()
        guard fstat(fd, &st) == 0 && (st.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) && st.st_size > 0 else {
            _ = close(fd); throw AndroidImageError.invalidRecord
        }
        let size = UInt64(st.st_size)
        guard size <= limit else { _ = close(fd); throw AndroidImageError.tooLarge }
        return (FileHandle(fileDescriptor: fd, closeOnDealloc: true), size)
    }
    private func inspect(_ handle: FileHandle, role: AndroidImageRole) throws -> ri_info {
        var info = ri_info()
        let rc = ri_inspect_fd(handle.fileDescriptor, &info)
        guard rc == 0 else { throw AndroidImageError.system(rc) }
        let rr = ri_validate_role(&info, role.rawValue)
        guard rr == 0 else { throw AndroidImageError.system(rr) }
        return info
    }
    private func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
    private func safeName(_ source: URL) -> String {
        let filtered = source.lastPathComponent.unicodeScalars.filter {
            $0.properties.generalCategory != .control && $0.properties.generalCategory != .format
        }
        var output = String.UnicodeScalarView()
        for scalar in filtered.prefix(128) { output.append(scalar) }
        return String(output)
    }
    public func importImage(_ source: URL, role: AndroidImageRole) throws -> AndroidImageRecord {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let (input, size) = try openRegular(source)
        defer { try? input.close() }
        _ = try inspect(input, role: role) // reject invalid headers before copying
        let id = UUID()
        let stage = root.appendingPathComponent(".import-" + id.uuidString.lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: stage) }
        let file = stage.appendingPathComponent("image.bin")
        let fd = file.path.withCString { open($0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600) }
        guard fd >= 0 else { throw AndroidImageError.system(errno) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? output.close() }
        var digest = SHA256(); var copied: UInt64 = 0
        while let block = try input.read(upToCount: 1024 * 1024), !block.isEmpty {
            try Task.checkCancellation()
            copied += UInt64(block.count)
            guard copied <= limit, copied <= size else { throw AndroidImageError.changed }
            digest.update(data: block)
            try output.write(contentsOf: block)
        }
        guard copied == size else { throw AndroidImageError.changed }
        try output.synchronize()
        try output.close()
        let (staged, actualSize) = try openRegular(file)
        defer { try? staged.close() }
        let info = try inspect(staged, role: role)
        guard actualSize == copied, info.file_bytes == copied,
              let format = AndroidImageFormat(rawValue: info.format) else { throw AndroidImageError.changed }
        let record = AndroidImageRecord(schema: 1, id: id, role: role, format: format,
            originalName: safeName(source), imported: Date(), sha256: hex(digest.finalize()),
            fileBytes: copied, logicalBytes: info.logical_bytes, version: info.version,
            blockSize: info.block_size, chunkCount: info.chunk_count,
            kernelBytes: info.kernel_bytes, ramdiskBytes: info.ramdisk_bytes, dtbBytes: info.dtb_bytes,
            checksumPresent: info.flags & UInt32(RI_CHECKSUM_PRESENT) != 0,
            signaturePresent: info.flags & UInt32(RI_SIGNATURE_PRESENT) != 0)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(record).write(to: stage.appendingPathComponent("metadata.json"), options: .withoutOverwriting)
        try Task.checkCancellation()
        // Publish a single directory only after both members are written.
        // A UUID collision must fail, never overwrite a prior image.
        try FileManager.default.moveItem(at: stage, to: directory(id))
        return record
    }

    public func load(_ id: UUID) throws -> AndroidImageRecord {
        let dir = directory(id)
        let attrs = try FileManager.default.attributesOfItem(atPath: dir.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory else { throw AndroidImageError.invalidRecord }
        let (metadata, size) = try openRegular(dir.appendingPathComponent("metadata.json"))
        defer { try? metadata.close() }
        guard size <= 65536, let data = try metadata.read(upToCount: 65537),
              data.count == Int(size) else { throw AndroidImageError.invalidRecord }
        let record = try JSONDecoder().decode(AndroidImageRecord.self, from: data)
        guard record.schema == 1, record.id == id, record.sha256.utf8.count == 64,
              record.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw AndroidImageError.invalidRecord
        }
        let (image, imageSize) = try openRegular(dir.appendingPathComponent("image.bin"))
        defer { try? image.close() }
        guard imageSize == record.fileBytes else { throw AndroidImageError.changed }
        return record
    }

    public func list() throws -> (records: [AndroidImageRecord], skipped: Int) {
        var records: [AndroidImageRecord] = []; var skipped = 0
        for name in try FileManager.default.contentsOfDirectory(atPath: root.path) {
            guard let id = UUID(uuidString: name), id.uuidString.lowercased() == name else { continue }
            do { records.append(try load(id)) } catch { skipped += 1 }
        }
        return (records.sorted { $0.imported > $1.imported }, skipped)
    }

    /// v0.0.44 catalog objects are not referenced by VM profiles yet.
    /// Future attachment support must add reference/lease protection first.
    public func remove(_ id: UUID) throws {
        _ = try load(id)
        try FileManager.default.removeItem(at: directory(id))
    }

    /// A matching digest establishes consistency with import, not authenticity.
    public func verify(_ id: UUID) throws {
        let record = try load(id)
        let (file, size) = try openRegular(directory(id).appendingPathComponent("image.bin"))
        defer { try? file.close() }
        let info = try inspect(file, role: record.role)
        guard info.format == record.format.rawValue, info.logical_bytes == record.logicalBytes,
              info.file_bytes == size else { throw AndroidImageError.changed }
        var hash = SHA256(); var count: UInt64 = 0
        while let data = try file.read(upToCount: 1024 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            count += UInt64(data.count); guard count <= size else { throw AndroidImageError.changed }
            hash.update(data: data)
        }
        guard count == size, hex(hash.finalize()) == record.sha256 else { throw AndroidImageError.changed }
    }
}
