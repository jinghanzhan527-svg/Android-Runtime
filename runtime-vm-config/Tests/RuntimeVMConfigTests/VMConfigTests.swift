import Foundation
import XCTest
import RuntimeVMConfig
import RuntimeDiskStore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

final class VMConfigTests: XCTestCase {
    func testPersistentProfilesAndRevisionConflict() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try VMProfileStore(directory: root)
        let p = VMProfile(name: "ARM64 Linux", boot: .linuxInitramfs,
                          kernelID: UUID(), initramfsID: UUID())
        XCTAssertTrue(p.matchesReferenceShape)
        let saved = try await store.create(p)
        XCTAssertEqual(saved.revision, 1)
        let reopened = try VMProfileStore(directory: root)
        let loaded = try await reopened.load(p.id)
        XCTAssertEqual(saved, loaded)
        var edit = loaded
        edit.memoryMiB = 1024
        let changed = try await reopened.update(edit, expectedRevision: 1)
        XCTAssertEqual(changed.revision, 2)
        XCTAssertFalse(changed.matchesReferenceShape)
        do {
            _ = try await reopened.update(edit, expectedRevision: 1)
            XCTFail("stale update must fail")
        } catch VMConfigError.conflict {}
        let ids = try await reopened.listIDs()
        XCTAssertEqual(ids, [p.id])
        do {
            _ = try await reopened.create(p)
            XCTFail("duplicate profile must fail")
        } catch {}
        let afterDuplicate = try await reopened.load(p.id)
        XCTAssertEqual(afterDuplicate, changed)
    }

    func testInvalidProfiles() throws {
        var p = VMProfile(name: "test", boot: .linuxInitramfs, kernelID: UUID(), initramfsID: UUID())
        try p.validate()
        p.memoryMiB = 9999
        XCTAssertThrowsError(try p.validate())
        p.memoryMiB = 512
        p.schemaVersion = 2
        XCTAssertThrowsError(try p.validate())
        p.schemaVersion = 1
        p.name = "bad\nname"
        XCTAssertThrowsError(try p.validate())
        p.name = "test"
        p.initramfsID = nil
        XCTAssertThrowsError(try p.validate())
    }

    func testPreparedPlanDoesNotLaunchAndHoldsDiskLease() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let assets = root.appendingPathComponent("assets")
        let logs = root.appendingPathComponent("serial")
        let disks = try RuntimeDiskStore(directoryURL: root.appendingPathComponent("disks"))
        let planner = try RuntimeVMPlanner(bootAssets: assets, serialLogs: logs, disks: disks)
        let disk = try await disks.create(capacityBytes: 8 * 1024 * 1024)
        let kernel = UUID(), initrd = UUID()
        // Dummy files: test planning only, never run QEMU.
        try Data([1]).write(to: assets.appendingPathComponent(kernel.uuidString.lowercased() + ".Image"))
        try Data([1]).write(to: assets.appendingPathComponent(initrd.uuidString.lowercased() + ".cpio.gz"))
        let profile = VMProfile(name: "disk test", boot: .linuxInitramfs,
                                kernelID: kernel, initramfsID: initrd, diskID: disk.id)
        var plan: VMPreparedLaunch? = try await planner.prepare(profile, executable: URL(fileURLWithPath: "/mock"))
        let vector = try XCTUnwrap(plan).withArguments { argc, argv in
            (0..<Int(argc)).map { String(cString: argv[$0]!) }
        }
        XCTAssertTrue(vector.contains("tcg,thread=single,tb-size=16"))
        XCTAssertTrue(vector.contains("virtio-blk-device,drive=data0"))
        XCTAssertTrue(vector.contains(where: { $0.contains("format=qcow2") }))
        XCTAssertTrue(vector.contains("-S"))
        do {
            _ = try await disks.acquire(disk.id)
            XCTFail("prepared plan must hold the lease")
        } catch DiskStoreError.system(let code) {
            XCTAssertEqual(code, EBUSY)
        }
        plan = nil
        let lease = try await disks.acquire(disk.id)
        lease.release()
    }
}
