import Foundation
import CRuntimeVMConfig

public enum VMCPU: UInt32, Codable, Sendable {
    case cortexA57 = 1
    /// Not validated on the embedded TCI build; use only for experiments.
    case maxExperimental = 2
}

public enum VMBoot: UInt32, Codable, Sendable {
    case bareMetalELF = 1
    case linuxInitramfs = 2
}

public enum VMConfigError: Error, Sendable {
    case invalidProfile
    case validation(Int32)
    case system(Int32)
    case conflict
    case missingOrInvalidAsset
    case invalidArgumentVector
}

public struct VMProfile: Codable, Identifiable, Sendable, Equatable {
    public var schemaVersion: UInt32
    public let id: UUID
    public var revision: UInt64
    public var name: String
    public var cpu: VMCPU
    public var vcpus: UInt32
    public var memoryMiB: UInt32
    public var boot: VMBoot
    public var kernelID: UUID
    public var initramfsID: UUID?
    public var diskID: UUID?
    public var verboseBoot: Bool

    public init(id: UUID = UUID(), name: String, boot: VMBoot, kernelID: UUID,
                initramfsID: UUID? = nil, diskID: UUID? = nil) {
        self.schemaVersion = 1
        self.id = id
        self.revision = 0
        self.name = name
        self.cpu = .cortexA57
        self.vcpus = 1
        self.memoryMiB = boot == .bareMetalELF ? 128 : 512
        self.boot = boot
        self.kernelID = kernelID
        self.initramfsID = initramfsID
        self.diskID = diskID
        self.verboseBoot = false
    }

    var coreConfig: rv_config {
        var value = rv_config()
        value.version = schemaVersion
        value.cpu_model = cpu.rawValue
        value.vcpus = vcpus
        value.memory_mib = memoryMiB
        value.boot_mode = boot.rawValue
        value.attach_disk = diskID == nil ? 0 : 1
        value.verbose_boot = verboseBoot ? 1 : 0
        return value
    }

    public func validate() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.unicodeScalars.count <= 64,
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              (boot == .linuxInitramfs) == (initramfsID != nil) else {
            throw VMConfigError.invalidProfile
        }
        var value = coreConfig
        let rc = rv_validate_config(&value)
        if rc != 0 { throw VMConfigError.validation(rc) }
    }

    /// Merely matches the previously used probe parameters; does not mean
    /// the physical iPad or the whole Linux runtime has passed validation.
    public var matchesReferenceShape: Bool {
        cpu == .cortexA57 && vcpus == 1 && diskID == nil &&
        ((boot == .bareMetalELF && memoryMiB == 128) ||
         (boot == .linuxInitramfs && memoryMiB == 512))
    }
}

public actor VMProfileStore {
    private let root: URL
    private let maxBytes = 65536

    /// Use one store instance for an app-owned profile directory.
    public init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let meta = try FileManager.default.attributesOfItem(atPath: directory.path)
        guard meta[.type] as? FileAttributeType == .typeDirectory else {
            throw VMConfigError.invalidProfile
        }
        self.root = directory
    }

    private func url(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString.lowercased() + ".json")
    }

    private func encode(_ p: VMProfile) throws -> Data {
        try p.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(p)
        guard data.count <= maxBytes else { throw VMConfigError.invalidProfile }
        return data
    }

    public func create(_ profile: VMProfile) throws -> VMProfile {
        guard profile.revision == 0 else { throw VMConfigError.conflict }
        var saved = profile
        saved.revision = 1
        let data = try encode(saved)
        let staging = root.appendingPathComponent(".tmp-" + UUID().uuidString)
        try data.write(to: staging, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: staging) }
        // Same-directory hard link publishes a complete file without replacing
        // a pre-existing UUID. A collision fails rather than losing settings.
        try FileManager.default.linkItem(at: staging, to: url(saved.id))
        return saved
    }

    public func load(_ id: UUID) throws -> VMProfile {
        let target = url(id)
        let meta = try FileManager.default.attributesOfItem(atPath: target.path)
        guard meta[.type] as? FileAttributeType == .typeRegular,
              let count = meta[.size] as? NSNumber, count.uint64Value <= UInt64(maxBytes) else {
            throw VMConfigError.invalidProfile
        }
        let data = try Data(contentsOf: target)
        guard data.count <= maxBytes else { throw VMConfigError.invalidProfile }
        let profile = try JSONDecoder().decode(VMProfile.self, from: data)
        guard profile.id == id, profile.revision > 0 else { throw VMConfigError.invalidProfile }
        try profile.validate()
        return profile
    }

    public func update(_ profile: VMProfile, expectedRevision: UInt64) throws -> VMProfile {
        let old = try load(profile.id)
        guard old.revision == expectedRevision, profile.revision == expectedRevision,
              expectedRevision < UInt64.max else { throw VMConfigError.conflict }
        var changed = profile
        changed.revision += 1
        let data = try encode(changed)
        try data.write(to: url(changed.id), options: .atomic)
        return changed
    }

    public func listIDs() throws -> [UUID] {
        try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { $0.hasSuffix(".json") }
            .compactMap { filename in
                guard let id = UUID(uuidString: String(filename.dropLast(5))),
                      id.uuidString.lowercased() + ".json" == filename else { return nil }
                return id
            }
            .sorted { $0.uuidString < $1.uuidString }
    }
}
