import XCTest
@testable import VMCore

final class MachineTests: XCTestCase {
    private var root: URL!
    private var library: Library!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        library = Library(root: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    func testStorageIsIndependentOfDisplayName() throws {
        var machine = Machine(.linux, name: "../../path")
        let folder = library.directory(machine)
        XCTAssertEqual(folder.deletingLastPathComponent().standardizedFileURL.path, root.standardizedFileURL.path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try library.save(machine)
        XCTAssertEqual(try library.load().machines, [machine])
        machine.name = "Renamed"
        machine.network = false
        try library.save(machine)
        XCTAssertEqual(try library.load().machines, [machine])
    }

    func testInvalidFoldersDontHideHealthyMachines() throws {
        let machine = Machine(.linux, name: "Debian")
        let folder = library.directory(machine)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try library.save(machine)
        try FileManager.default.copyItem(at: folder, to: root.appending(path: "Other.kernest"))
        try FileManager.default.createDirectory(at: root.appending(path: "Broken.kernest"), withIntermediateDirectories: false)
        let result = try library.load()
        XCTAssertEqual(result.machines, [machine])
        XCTAssertEqual(result.errors.count, 2)
    }

    func testResourceLimits() throws {
        var machine = Machine(.mac, name: "Mac")
        try machine.check()
        machine.disk = 4
        XCTAssertThrowsError(try machine.check())
        machine.disk = 64
        machine.memory = -1
        XCTAssertThrowsError(try machine.check())
        machine.memory = 4
        machine.minimumMemory = 6
        XCTAssertThrowsError(try machine.check())
        machine.minimumMemory = 4
        machine.cpus = Machine.maxCPU + 1
        XCTAssertThrowsError(try machine.check())
        machine.cpus = 2
        machine.name = "   "
        XCTAssertThrowsError(try machine.check())
    }

    func testMissingOrWrongMediaCanBeEjected() throws {
        var machine = Machine(.linux, name: "Linux")
        let image = root.appending(path: "debian-amd64.iso")
        machine.iso = image
        XCTAssertThrowsError(try machine.check())
        try Data().write(to: image)
        XCTAssertThrowsError(try machine.check())
        machine.iso = nil
        try machine.check()
    }

    func testAlpineIndexAndVerification() throws {
        let index = """
        ---
        -
          flavor: alpine-standard
          file: other.iso
        -
          flavor: alpine-virt
          file: alpine-virt-3.22.1-aarch64.iso
          sha256: ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
        """
        let release = try AlpineRelease(index: index)
        XCTAssertEqual(release.filename, "alpine-virt-3.22.1-aarch64.iso")
        let file = root.appending(path: release.filename)
        try Data("abc".utf8).write(to: file)
        XCTAssertTrue(try release.verify(file))
        try Data("abcd".utf8).write(to: file)
        XCTAssertFalse(try release.verify(file))
        XCTAssertThrowsError(try AlpineRelease(index: index.replacingOccurrences(of: "file: alpine", with: "file: ../alpine")))
        XCTAssertThrowsError(try AlpineRelease(index: index.replacingOccurrences(of: "sha256", with: "sha1")))
    }
}

extension MachineTests {
    func testLegacyAndSharedMachines() throws {
        var machine = Machine(.linux, name: "Builder")
        let data = try JSONEncoder().encode(machine)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("shares"))
        XCTAssertTrue(try JSONDecoder().decode(Machine.self, from: data).sharedFolders.isEmpty)

        machine.sharedFolders = [SharedFolder(url: root)]
        XCTAssertTrue(machine.sharedFolders[0].readOnly)
        try machine.check()
        machine.sharedFolders[0].readOnly = false
        XCTAssertEqual(try JSONDecoder().decode(Machine.self, from: JSONEncoder().encode(machine)), machine)
        machine.sharedFolders.append(SharedFolder(url: root))
        XCTAssertThrowsError(try machine.check())
        machine.sharedFolders[1].name = "../bad"
        XCTAssertThrowsError(try machine.check())
        machine.sharedFolders = [SharedFolder(url: root.appending(path: "missing"))]
        XCTAssertThrowsError(try machine.check())
    }

    func testResolutionAndExclusion() throws {
        let machine = Machine(.linux, name: "Linux")
        let folder = library.directory(machine)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try library.save(machine)
        XCTAssertEqual(try library.resolve("linux"), machine)
        let other = Machine(.mac, name: "Linux")
        try FileManager.default.createDirectory(at: library.directory(other), withIntermediateDirectories: false)
        try library.save(other)
        XCTAssertThrowsError(try library.resolve("Linux"))
        XCTAssertEqual(try library.resolve(machine.id.uuidString), machine)
        XCTAssertThrowsError(try library.resolve("missing"))

        try withExtendedLifetime(MachineLock(folder)) {
            XCTAssertThrowsError(try MachineLock(folder))
            XCTAssertThrowsError(try library.save(machine))
            XCTAssertThrowsError(try library.trash(machine))
        }
        try library.save(machine)
        try Data("stale".utf8).write(to: folder.appending(path: ".runtime.json"))
        XCTAssertNil(try library.runtime(machine))
    }

    @MainActor
    func testStopRequestTargetsOnlyCurrentRun() async throws {
        let lock = try MachineLock(root)
        let stopped = expectation(description: "shutdown")
        try lock.listen(headless: true) { force in
            XCTAssertFalse(force)
            stopped.fulfill()
        }
        try lock.publish("Running")
        let status = try XCTUnwrap(MachineLock.current(in: root))
        XCTAssertTrue(status.headless)
        XCTAssertEqual(status.phase, "Running")
        try status.requestStop(force: false)
        await fulfillment(of: [stopped], timeout: 3)
        withExtendedLifetime(lock) {}
    }

    @MainActor
    func testImportRejectsNonDisk() async throws {
        let disk = root.appending(path: "invalid.img")
        try Data(count: 1024).write(to: disk)
        do {
            _ = try await library.importLinux(name: "test", disk: disk)
            XCTFail("Non-disk data should be rejected")
        } catch {
            XCTAssertTrue(try library.load().machines.isEmpty)
        }
    }
}
