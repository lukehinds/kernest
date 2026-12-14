import Darwin
import Foundation
import notify

package struct RuntimeInfo: Codable, Equatable {
    package let id: UUID
    package let headless: Bool
    package var phase: String

    fileprivate func channel(force: Bool) -> String {
        "user.uid.\(getuid()).dev.kernest.\(id.uuidString)." + (force ? "force" : "stop")
    }

    package func requestStop(force: Bool) throws {
        guard notify_post(channel(force: force)) == NOTIFY_STATUS_OK else {
            throw VMError("Could not send the shutdown request.")
        }
    }
}

// The file stays in place. The OS releases the advisory lock even on a crash.
// Treat the separate, atomically replaced status record as valid only while locked.
package final class MachineLock {
    private let fd: Int32
    private let status: URL
    private var observers: [Int32] = []
    private var run: RuntimeInfo?

    private static func openLock(_ directory: URL, flags: Int32) throws -> Int32 {
        let fd = open(directory.appending(path: ".lock").path, flags | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw VMError("Cannot open the machine lock. Check the VM folder permissions.") }
        return fd
    }

    package init(_ directory: URL) throws {
        let file = try Self.openLock(directory, flags: O_CREAT | O_RDWR)
        guard flock(file, LOCK_EX | LOCK_NB) == 0 else {
            close(file)
            throw VMError("This machine is already running or being edited.")
        }
        fd = file
        status = directory.appending(path: ".runtime.json")
        unlink(status.path)
    }

    package static func current(in directory: URL) throws -> RuntimeInfo? {
        let url = directory.appending(path: ".runtime.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let fd = try openLock(directory, flags: O_RDONLY)
        defer { close(fd) }
        if flock(fd, LOCK_SH | LOCK_NB) == 0 { return nil }
        guard errno == EWOULDBLOCK else { throw VMError("Could not check the machine lock.") }
        do { return try JSONDecoder().decode(RuntimeInfo.self, from: Data(contentsOf: url)) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    @MainActor
    package func listen(headless: Bool, onStop: @escaping @MainActor (Bool) -> Void) throws {
        let info = RuntimeInfo(id: UUID(), headless: headless, phase: "Starting")
        for force in [false, true] {
            var token: Int32 = 0
            let result = notify_register_dispatch(info.channel(force: force), &token, .main) { _ in
                MainActor.assumeIsolated { onStop(force) }
            }
            guard result == NOTIFY_STATUS_OK else { throw VMError("Could not register the VM control channel.") }
            observers.append(token)
        }
        run = info
        try publish(info.phase)
    }

    package func publish(_ phase: String) throws {
        guard var info = run else { return }
        info.phase = phase
        try JSONEncoder().encode(info).write(to: status, options: .atomic)
    }

    deinit {
        for token in observers { notify_cancel(token) }
        if run != nil { unlink(status.path) }
        close(fd)
    }
}

extension Library {
    package func resolve(_ key: String) throws -> Machine {
        let machines = try load().machines
        if let id = UUID(uuidString: key), let machine = machines.first(where: { $0.id == id }) { return machine }
        let matches = machines.filter { $0.name.caseInsensitiveCompare(key) == .orderedSame }
        guard let machine = matches.first else { throw VMError("No machine named \(key). Run kernest list.") }
        guard matches.count == 1 else { throw VMError("More than one machine named \(key). Use its UUID.") }
        return machine
    }

    package func runtime(_ machine: Machine) throws -> RuntimeInfo? {
        try MachineLock.current(in: directory(machine))
    }
}
