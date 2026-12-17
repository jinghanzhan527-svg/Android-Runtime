import Foundation
import CRuntimeVMConfig
import RuntimeDiskStore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Owns argv allocations and the disk lease. Retain this object from before
/// qemu_init until after qemu_cleanup, even if QEMU keeps argument pointers.
public protocol RuntimeLaunchArguments: AnyObject, Sendable {
    var serialURL: URL { get }
    func withArguments<T>(_ body: (Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) throws -> T) throws -> T
}

public final class VMPreparedLaunch: RuntimeLaunchArguments, @unchecked Sendable {
    public let serialURL: URL
    public let profileID: UUID
    private var args: rv_argv
    private let diskLease: DiskLease?
    private let mutex = NSLock()

    fileprivate init(profileID: UUID, serialURL: URL, args: rv_argv, lease: DiskLease?) {
        self.profileID = profileID
        self.serialURL = serialURL
        self.args = args
        self.diskLease = lease
    }

    public func withArguments<T>(_ body: (Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) throws -> T) throws -> T {
        mutex.lock()
        defer { mutex.unlock() }
        guard let argv = args.argv, args.argc > 0 else { throw VMConfigError.invalidArgumentVector }
        return try body(args.argc, argv)
    }

    deinit {
        rv_free_argv(&args)
        diskLease?.release()
    }
}

private func withOptionalCString<T>(_ value: String?, _ body: (UnsafePointer<CChar>?) -> T) -> T {
    if let value { return value.withCString { body($0) } }
    return body(nil)
}

public actor RuntimeVMPlanner {
    private let assets: URL
    private let logs: URL
    private let diskStore: RuntimeDiskStore

    /// These are private directories supplied by the app, never arbitrary
    /// paths supplied by a profile or a guest.
    public init(bootAssets: URL, serialLogs: URL, disks: RuntimeDiskStore) throws {
        for directory in [bootAssets, serialLogs] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let meta = try FileManager.default.attributesOfItem(atPath: directory.path)
            guard meta[.type] as? FileAttributeType == .typeDirectory else {
                throw VMConfigError.missingOrInvalidAsset
            }
        }
        self.assets = bootAssets
        self.logs = serialLogs
        self.diskStore = disks
    }

    private func asset(_ id: UUID, suffix: String, max: UInt64) throws -> URL {
        let path = assets.appendingPathComponent(id.uuidString.lowercased() + suffix)
        let meta = try FileManager.default.attributesOfItem(atPath: path.path)
        guard meta[.type] as? FileAttributeType == .typeRegular,
              let count = meta[.size] as? NSNumber,
              count.uint64Value > 0, count.uint64Value <= max else {
            throw VMConfigError.missingOrInvalidAsset
        }
        return path
    }

    /// Only prepares a launch plan; it neither invokes QEMU nor allocates RAM.
    /// Use the native pthread and process-lifetime cleanup path from the
    /// existing runtime when the actual runtime integration is implemented.
    public func prepare(_ profile: VMProfile, executable: URL) async throws -> VMPreparedLaunch {
        try profile.validate()
        guard executable.isFileURL else { throw VMConfigError.invalidProfile }
        let kernel = try asset(profile.kernelID,
                               suffix: profile.boot == .bareMetalELF ? ".elf" : ".Image",
                               max: 128 * 1024 * 1024)
        let initrd = try profile.initramfsID.map {
            try asset($0, suffix: ".cpio.gz", max: 512 * 1024 * 1024)
        }
        var lease: DiskLease?
        if let id = profile.diskID { lease = try await diskStore.acquire(id) }

        let serial = logs.appendingPathComponent(UUID().uuidString.lowercased() + ".log")
        let fd = serial.path.withCString { open($0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600) }
        if fd < 0 {
            let rc = errno
            lease?.release()
            throw VMConfigError.system(rc)
        }
        _ = close(fd)
        var core = profile.coreConfig
        var built = rv_argv()
        let rc = executable.path.withCString { e in
            kernel.path.withCString { k in
                withOptionalCString(initrd?.path) { i in
                    withOptionalCString(lease?.url.path) { d in
                        serial.path.withCString { s in rv_build_argv(&core, e, k, i, d, s, &built) }
                    }
                }
            }
        }
        if rc != 0 {
            lease?.release()
            try? FileManager.default.removeItem(at: serial)
            throw VMConfigError.validation(rc)
        }
        return VMPreparedLaunch(profileID: profile.id, serialURL: serial, args: built, lease: lease)
    }
}
