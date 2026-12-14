import XCTest
@testable import VMCore
@testable import Provisioning

final class ProvisioningTests: XCTestCase {
    private var root: URL!
    private var library: Library!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        library = Library(root: root.appending(path: "Machines"))
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func project(_ yaml: String) throws -> Project {
        let file = root.appending(path: "kernest.yaml")
        try Data(yaml.utf8).write(to: file)
        return try Project(file: file)
    }

    func testRelativePathsAndStableShares() throws {
        try Data().write(to: root.appending(path: "linux.iso"))
        let config = try project("""
        name: "Linux #2"
        image: linux.iso
        cpus: 2
        memory: 2 GiB
        disk: 10G
        network: off
        shares:
          - path: .
            name: source
        """)
        let vm = try config.draft()
        XCTAssertEqual(vm.name, "Linux #2")
        XCTAssertEqual(vm.iso?.path, root.appending(path: "linux.iso").path)
        XCTAssertEqual(vm.cpus, 2)
        XCTAssertEqual(vm.memory, 2)
        XCTAssertEqual(vm.disk, 10)
        XCTAssertFalse(vm.network)
        XCTAssertEqual(vm.sharedFolders.first?.name, "source")
        XCTAssertEqual(vm.sharedFolders.first?.readOnly, true)
        XCTAssertEqual(try config.draft(existing: vm), vm)
        var installed = vm
        installed.iso = nil
        XCTAssertNil(try config.draft(existing: installed).iso)
    }

    func testInvalidConfiguration() throws {
        for entry in ["cpuus: 1", "cpus: 0", "cpus: 1\ncpus: 2", "memory: 0GiB",
                      "disk: 99999", "network: maybe", "shares: nope", "provision: echo",
                      "shares: [{path: ., readOnly: 0}]", "image: other"] {
            XCTAssertThrowsError(try project("name: sample\nimage: alpine\n" + entry).draft(), entry)
        }
    }

    func testProjectIdentityAndGrowth() throws {
        let previous = try project(Project.template).draft()
        let different = try project("name: dev\nimage: other.iso")
        XCTAssertThrowsError(try different.draft(existing: previous))
        let smaller = try project("name: dev\nimage: alpine\ndisk: 4")
        XCTAssertThrowsError(try smaller.draft(existing: previous))
        let disk = root.appending(path: "test.img")
        try Data("keep".utf8).write(to: disk)
        try library.growDisk(disk, to: 1)
        let handle = try FileHandle(forReadingFrom: disk)
        defer { try? handle.close() }
        XCTAssertEqual(try handle.read(upToCount: 4), Data("keep".utf8))
        XCTAssertEqual(try handle.seekToEnd(), gib)
        XCTAssertThrowsError(try library.growDisk(disk, to: 0))
    }

    @MainActor
    func testNextBootChangesDoNotTouchDisk() throws {
        let original = Machine(.linux, name: "dev")
        let folder = library.directory(original)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try library.save(original)
        let owner = try MachineLock(folder)
        try owner.listen(headless: true) { _ in }
        try owner.publish("Running")
        var changed = original
        changed.cpus = 2
        changed.name = "updated"
        XCTAssertTrue(try library.update(changed, replacing: original))
        XCTAssertEqual(try library.stored(changed), changed)
        XCTAssertThrowsError(try library.update(original, replacing: original))
        var grow = changed
        grow.disk += 1
        XCTAssertThrowsError(try library.update(grow, replacing: changed))
        XCTAssertEqual(try library.runtime(original)?.phase, "Running")
        withExtendedLifetime(owner) {}
    }

    func testCloudSeed() throws {
        let id = UUID()
        let iso = try CloudSeed.create(script: "echo ready", id: id)
        defer { try? FileManager.default.removeItem(at: iso.deletingLastPathComponent()) }
        let data = try Data(contentsOf: iso)
        for marker in ["CIDATA", "instance-id: kernest-\(id)", "#!/bin/sh\nset -e\necho ready"] {
            XCTAssertNotNil(data.range(of: Data(marker.utf8)))
        }
    }
}
