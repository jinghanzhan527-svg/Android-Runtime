import Foundation
import CRuntimeDisk
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public struct DiskInfo: Sendable {
    public let id: UUID
    public let virtualBytes: UInt64
    public let fileBytes: UInt64
    public let allocatedBytes: UInt64
    public let clusterBytes: UInt32

    fileprivate init(id: UUID, raw: rdisk_info) {
        self.id = id
        self.virtualBytes = raw.virtual_bytes
        self.fileBytes = raw.file_bytes
        self.allocatedBytes = raw.allocated_bytes
        self.clusterBytes = raw.cluster_bytes
    }
}

public enum DiskStoreError: Error, Sendable {
    case system(Int32)
}

public final class DiskLease: @unchecked Sendable {
    public let url: URL
    public let info: DiskInfo
    private var fd: Int32
    private let mutex = NSLock()

    fileprivate init(url: URL, info: DiskInfo, fd: Int32) {
        self.url = url
        self.info = info
        self.fd = fd
    }
    /// Retain the lease until the VM has stopped and QEMU cleanup returns.
    public func release() {
        mutex.lock()
        defer { mutex.unlock() }
        if fd >= 0 {
            rdisk_release(fd)
            fd = -1
        }
    }
    deinit { release() }
}

public actor RuntimeDiskStore {
    private let root: URL
    private let directory: Int32

    /// Pass an app-owned directory (normally Application Support/RuntimeDisks).
    public init(directoryURL: URL) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let fd = directoryURL.path.withCString { open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }
        guard fd >= 0 else { throw DiskStoreError.system(errno) }
        self.root = directoryURL
        self.directory = fd
    }

    deinit { _ = close(directory) }

    private func filename(_ id: UUID) -> String {
        id.uuidString.lowercased() + ".qcow2"
    }

    public func create(capacityBytes: UInt64, id: UUID = UUID()) throws -> DiskInfo {
        let rc = filename(id).withCString { rdisk_create_at(directory, $0, capacityBytes) }
        guard rc == 0 else { throw DiskStoreError.system(rc) }
        return try inspect(id)
    }

    /// Files are the persistent catalog; no separate JSON index can go stale.
    /// Lock/temp files and unrelated data are deliberately excluded.
    public func listIDs() throws -> [UUID] {
        try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { $0.hasSuffix(".qcow2") }
            .compactMap { name in
                guard let id = UUID(uuidString: String(name.dropLast(6))),
                      filename(id) == name else { return nil }
                return id
            }
            .sorted { $0.uuidString < $1.uuidString }
    }

    public func inspect(_ id: UUID) throws -> DiskInfo {
        var raw = rdisk_info()
        let rc = filename(id).withCString { rdisk_inspect_at(directory, $0, &raw) }
        guard rc == 0 else { throw DiskStoreError.system(rc) }
        return DiskInfo(id: id, raw: raw)
    }

    public func acquire(_ id: UUID) throws -> DiskLease {
        var raw = rdisk_info()
        var leaseFD: Int32 = -1
        let name = filename(id)
        let rc = name.withCString { rdisk_acquire_at(directory, $0, &raw, &leaseFD) }
        guard rc == 0 else { throw DiskStoreError.system(rc) }
        return DiskLease(url: root.appendingPathComponent(name), info: DiskInfo(id: id, raw: raw), fd: leaseFD)
    }
}
