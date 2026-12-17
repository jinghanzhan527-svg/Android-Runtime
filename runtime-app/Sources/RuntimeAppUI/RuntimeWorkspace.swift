import Foundation
import RuntimeDiskStore
import RuntimeVMConfig
import Darwin

enum WorkspaceError: LocalizedError {
    case invalidAsset, assetTooLarge, invalidDiskCapacity, unavailableExecutable
    var errorDescription: String? {
        switch self {
        case .invalidAsset: return "Invalid or unsupported ARM64 boot asset."
        case .assetTooLarge: return "Boot asset exceeds its size limit."
        case .invalidDiskCapacity: return "Disk must be 1–32 GiB."
        case .unavailableExecutable: return "App executable unavailable."
        }
    }
}

struct ProfileDraft: Sendable {
    var name = "New virtual machine"
    var linux = true
    var kernel: URL?
    var initramfs: URL?
    var memoryMiB: UInt32 = 512
    var vcpus: UInt32 = 1
    var diskID: UUID?
}

actor RuntimeWorkspace {
    private let assets: URL
    let profiles: VMProfileStore
    let disks: RuntimeDiskStore
    let planner: RuntimeVMPlanner

    init(root: URL) throws {
        let assets = root.appendingPathComponent("BootAssets", isDirectory: true)
        let serial = root.appendingPathComponent("SerialLogs", isDirectory: true)
        let profiles = try VMProfileStore(directory: root.appendingPathComponent("Profiles"))
        let disks = try RuntimeDiskStore(directoryURL: root.appendingPathComponent("Disks"))
        self.assets = assets
        self.profiles = profiles
        self.disks = disks
        self.planner = try RuntimeVMPlanner(bootAssets: assets, serialLogs: serial, disks: disks)
    }

    func catalog() async throws -> ([VMProfile], [DiskInfo], Int) {
        var result: [VMProfile] = []
        var diskList: [DiskInfo] = []
        var invalid = 0
        for id in try await profiles.listIDs() {
            do { result.append(try await profiles.load(id)) }
            catch { invalid += 1 }
        }
        for id in try await disks.listIDs() {
            do { diskList.append(try await disks.inspect(id)) }
            catch { invalid += 1 }
        }
        return (result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, diskList, invalid)
    }

    func createDisk(gib: Int) async throws -> DiskInfo {
        guard (1...32).contains(gib) else { throw WorkspaceError.invalidDiskCapacity }
        return try await disks.create(capacityBytes: UInt64(gib) * 1024 * 1024 * 1024)
    }

    private enum AssetKind {
        case elf, image, initramfs
        var suffix: String {
            switch self { case .elf: return ".elf"; case .image: return ".Image"; case .initramfs: return ".cpio.gz" }
        }
        var limit: UInt64 { self == .initramfs ? 512 * 1024 * 1024 : 128 * 1024 * 1024 }
        func validate(_ h: [UInt8]) -> Bool {
            switch self {
            case .elf:
                return h.count >= 64 && Array(h.prefix(6)) == [0x7f,0x45,0x4c,0x46,2,1] &&
                    h[18] == 183 && h[19] == 0
            case .image:
                return h.count >= 64 && Array(h[56..<60]) == [0x41,0x52,0x4d,0x64]
            case .initramfs:
                return h.count >= 3 && Array(h.prefix(3)) == [0x1f,0x8b,8]
            }
        }
    }

    // Picker URL is user-selected. Never execute it on the host, preserve its
    // arbitrary filename, extract archives, or use it as a shell argument.
    // Only basic header verification; not full image validation or provenance.
    private func importAsset(_ source: URL, as kind: AssetKind) throws -> (UUID, URL) {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        guard source.isFileURL else { throw WorkspaceError.invalidAsset }
        let fd = source.path.withCString { open($0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK) }
        guard fd >= 0 else { throw WorkspaceError.invalidAsset }
        let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? input.close() }
        var st = stat()
        guard fstat(fd, &st) == 0 && (st.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) &&
            st.st_size > 0 else { throw WorkspaceError.invalidAsset }
        guard UInt64(st.st_size) <= kind.limit else { throw WorkspaceError.assetTooLarge }
        let header = try input.read(upToCount: 64) ?? Data()
        guard kind.validate(Array(header)) else { throw WorkspaceError.invalidAsset }
        let id = UUID()
        let destination = assets.appendingPathComponent(id.uuidString.lowercased() + kind.suffix)
        let staging = assets.appendingPathComponent(".import-" + UUID().uuidString)
        let outFD = staging.path.withCString { open($0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600) }
        guard outFD >= 0 else { throw WorkspaceError.invalidAsset }
        let output = FileHandle(fileDescriptor: outFD, closeOnDealloc: true)
        defer { try? output.close(); try? FileManager.default.removeItem(at: staging) }
        try output.write(contentsOf: header)
        var bytes = UInt64(header.count)
        while let data = try input.read(upToCount: 256 * 1024), !data.isEmpty {
            bytes += UInt64(data.count)
            guard bytes <= kind.limit else { throw WorkspaceError.assetTooLarge }
            try output.write(contentsOf: data)
        }
        guard bytes == UInt64(st.st_size) else { throw WorkspaceError.invalidAsset }
        try output.synchronize()
        try output.close()
        try FileManager.default.linkItem(at: staging, to: destination)
        return (id, destination)
    }

    func createProfile(_ draft: ProfileDraft) async throws -> VMProfile {
        guard let kernel = draft.kernel, (!draft.linux || draft.initramfs != nil) else {
            throw WorkspaceError.invalidAsset
        }
        var created: [URL] = []
        do {
            let (kernelID, path) = try importAsset(kernel, as: draft.linux ? .image : .elf)
            created.append(path)
            var initID: UUID?
            if draft.linux, let source = draft.initramfs {
                let (id, path) = try importAsset(source, as: .initramfs)
                created.append(path); initID = id
            }
            var p = VMProfile(name: draft.name, boot: draft.linux ? .linuxInitramfs : .bareMetalELF,
                kernelID: kernelID, initramfsID: initID, diskID: draft.linux ? draft.diskID : nil)
            p.memoryMiB = draft.memoryMiB; p.vcpus = draft.vcpus
            return try await profiles.create(p)
        } catch {
            for url in created { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    func update(_ profile: VMProfile) async throws -> VMProfile {
        try await profiles.update(profile, expectedRevision: profile.revision)
    }

    func acquireAndroidData(_ id: UUID) async throws -> DiskLease {
        try await disks.acquire(id)
    }

    func prepare(_ profile: VMProfile, executable: URL) async throws -> VMPreparedLaunch {
        let stored = try await profiles.load(profile.id)
        guard stored == profile else { throw VMConfigError.conflict }
        return try await planner.prepare(stored, executable: executable)
    }
}
