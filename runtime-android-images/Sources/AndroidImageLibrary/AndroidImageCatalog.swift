import Foundation
import CryptoKit
import CAndroidImage
import Darwin
import RuntimeDiskStore
import RuntimeVMConfig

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

    /// Catalog objects are not directly attached to VMs: v0.0.45 stages
    /// private copies under the actor before starting a launch. Future
    /// direct-attachment support must add reference/lease protection.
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

public struct AndroidVirtRequest: Sendable {
    public let boot: UUID
    public let initBoot: UUID?
    public let system: UUID
    public let vendor: UUID?
    public let data: UUID
    public let memoryMiB: UInt32
    public let vcpus: UInt32
    public let compatibleDevelopmentBuild: Bool
    public init(boot: UUID, initBoot: UUID?, system: UUID, vendor: UUID?, data: UUID,
                memoryMiB: UInt32, vcpus: UInt32, compatibleDevelopmentBuild: Bool) {
        self.boot = boot; self.initBoot = initBoot; self.system = system; self.vendor = vendor
        self.data = data; self.memoryMiB = memoryMiB; self.vcpus = vcpus
        self.compatibleDevelopmentBuild = compatibleDevelopmentBuild
    }
}
public enum AndroidVirtError: LocalizedError {
    case unsupportedBundle, native(Int32)
    public var errorDescription: String? {
        switch self {
        case .unsupportedBundle: return "Use a trusted Android development build explicitly configured for QEMU ARM virt."
        case .native(let code): return "Android boot preparation failed (code \(code))."
        }
    }
}
private func virtCancelled(_ context: UnsafeMutableRawPointer?) -> Int32 {
    Task<Never, Never>.isCancelled ? 1 : 0
}
private func optionalCString<T>(_ value: String?, _ body: (UnsafePointer<CChar>?) throws -> T) rethrows -> T {
    if let value { return try value.withCString { try body($0) } }
    return try body(nil)
}
/// One prepared native launch. Staging and the disk lease are retained
/// through the worker join by RuntimeVMSession. The serial log is retained
/// separately for diagnostics.
public final class AndroidVirtPreparedLaunch: RuntimeLaunchArguments, @unchecked Sendable {
    public let serialURL: URL
    private let stage: URL
    private let data: DiskLease
    private let lock = NSLock()
    private var args: rb_argv
    fileprivate init(serial: URL, stage: URL, data: DiskLease, args: rb_argv) {
        serialURL = serial; self.stage = stage; self.data = data; self.args = args
    }
    public func withArguments<T>(_ body: (Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        guard let argv = args.argv, args.argc > 0 else { throw AndroidVirtError.unsupportedBundle }
        return try body(args.argc, argv)
    }
    deinit {
        rb_free_argv(&args)
        data.release()
        try? FileManager.default.removeItem(at: stage)
    }
}

extension AndroidImageCatalog {
    // Actor executes this without suspension between verification and staging.
    // The catalog is private; imported source files are never attached directly.
    private func source(_ id: UUID, role: AndroidImageRole) throws -> FileHandle {
        let record = try load(id)
        guard record.role == role else { throw AndroidVirtError.unsupportedBundle }
        let (handle, size) = try openRegular(directory(id).appendingPathComponent("image.bin"))
        do {
            let info = try inspect(handle, role: role)
            guard info.format == record.format.rawValue, info.logical_bytes == record.logicalBytes,
                  size == record.fileBytes else { throw AndroidImageError.changed }
            var hash = SHA256(); var count: UInt64 = 0
            while let bytes = try handle.read(upToCount: 1024 * 1024), !bytes.isEmpty {
                try Task.checkCancellation()
                count += UInt64(bytes.count)
                guard count <= size else { throw AndroidImageError.changed }
                hash.update(data: bytes)
            }
            guard count == size, hex(hash.finalize()) == record.sha256 else { throw AndroidImageError.changed }
            try handle.seek(toOffset: 0)
            return handle
        } catch {
            try? handle.close()
            throw error
        }
    }
    private func newOutput(_ url: URL) throws -> FileHandle {
        let fd = url.path.withCString { open($0, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600) }
        guard fd >= 0 else { throw AndroidImageError.system(errno) }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }
    private func stagePartition(_ id: UUID, _ role: AndroidImageRole, _ destination: URL) throws {
        let input = try source(id, role: role); defer { try? input.close() }
        let output = try newOutput(destination); defer { try? output.close() }
        let rc = rb_stage_partition(input.fileDescriptor, output.fileDescriptor, virtCancelled, nil)
        guard rc == 0 else { throw AndroidVirtError.native(rc) }
        try output.close()
    }

    /// Experimental direct boot for a developer-built ARM virt bundle only.
    /// No extraction of super, vendor_boot assembly, stock firmware flashing,
    /// AVB modification, or assumption of Android framework boot readiness.
    public func prepareVirt(_ request: AndroidVirtRequest, executable: URL,
                            stageRoot: URL, logRoot: URL,
                            data: DiskLease) throws -> AndroidVirtPreparedLaunch {
        guard request.compatibleDevelopmentBuild, executable.isFileURL,
              request.data == data.info.id,
              (1024...2048).contains(request.memoryMiB), request.memoryMiB % 256 == 0,
              (1...2).contains(request.vcpus) else { throw AndroidVirtError.unsupportedBundle }
        for root in [stageRoot, logRoot] {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let attrs = try FileManager.default.attributesOfItem(atPath: root.path)
            guard attrs[.type] as? FileAttributeType == .typeDirectory else { throw AndroidImageError.invalidRecord }
        }
        let id = UUID().uuidString.lowercased()
        let stage = stageRoot.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let serial = logRoot.appendingPathComponent(id + ".log")
        var success = false, serialCreated = false
        defer {
            if !success {
                try? FileManager.default.removeItem(at: stage)
                if serialCreated { try? FileManager.default.removeItem(at: serial) }
            }
        }
        let kernel = stage.appendingPathComponent("kernel.Image")
        let ramdisk = stage.appendingPathComponent("ramdisk")
        let system = stage.appendingPathComponent("system.raw")
        let vendor = request.vendor.map { _ in stage.appendingPathComponent("vendor.raw") }

        let boot = try source(request.boot, role: .boot); defer { try? boot.close() }
        let initBoot = try request.initBoot.map { try source($0, role: .initBoot) }
        defer { try? initBoot?.close() }
        let ko = try newOutput(kernel); defer { try? ko.close() }
        let ro = try newOutput(ramdisk); defer { try? ro.close() }
        let rc = rb_extract(boot.fileDescriptor, initBoot?.fileDescriptor ?? -1,
                            ko.fileDescriptor, ro.fileDescriptor, virtCancelled, nil)
        guard rc == 0 else { throw AndroidVirtError.native(rc) }
        try ko.close(); try ro.close()
        try stagePartition(request.system, .system, system)
        if let vendorID = request.vendor, let vendor { try stagePartition(vendorID, .vendor, vendor) }
        let log = try newOutput(serial); serialCreated = true; try log.close()
        try Task.checkCancellation()
        var args = rb_argv()
        let build = executable.path.withCString { e in
            kernel.path.withCString { k in
                ramdisk.path.withCString { r in
                    system.path.withCString { s in
                        optionalCString(vendor?.path) { v in
                            data.url.path.withCString { d in
                                serial.path.withCString { l in
                                    rb_build_argv(e,k,r,s,v,d,l,request.memoryMiB,request.vcpus,&args)
                                }
                            }
                        }
                    }
                }
            }
        }
        guard build == 0 else { throw AndroidVirtError.native(build) }
        success = true
        return AndroidVirtPreparedLaunch(serial: serial, stage: stage, data: data, args: args)
    }
}
