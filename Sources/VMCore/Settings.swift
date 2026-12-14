import Darwin
import Foundation

package struct Resources {
    package var cpus: Int?
    package var memory: Int?
    package var disk: Int?
    package var network: Bool?

    package init() {}

    package static func number(_ value: String, field: String) throws -> Int {
        var input = value.lowercased().trimmingCharacters(in: .whitespaces)
        if field != "cpus", let suffix = ["gib", "gb", "g"].first(where: { input.hasSuffix($0) }) {
            input.removeLast(suffix.count)
        }
        guard let number = Int(input.trimmingCharacters(in: .whitespaces)), number > 0 else {
            throw VMError("Invalid \(field). Use a positive whole number\(field == "cpus" ? "" : " in GiB").")
        }
        return number
    }

    package static func networkEnabled(_ input: String) throws -> Bool {
        switch input.lowercased() {
        case "nat", "on", "true": return true
        case "off", "false": return false
        default: throw VMError("Network must be nat or off.")
        }
    }

    package func apply(to machine: inout Machine) {
        if let cpus { machine.cpus = cpus }
        if let memory { machine.memory = memory }
        if let disk { machine.disk = disk }
        if let network { machine.network = network }
    }
}

extension Library {
    func growDisk(_ disk: URL, to capacity: Int) throws {
        let fd = open(disk.path, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw VMError("Cannot open the virtual disk.") }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        let size = UInt64(capacity) * gib
        guard try file.seekToEnd() <= size else { throw VMError("Cannot shrink a virtual disk.") }
        try file.truncate(atOffset: size)
    }

    package func stored(_ machine: Machine) throws -> Machine {
        let data = try Data(contentsOf: directory(machine).appending(path: "Machine.json"))
        return try JSONDecoder().decode(Machine.self, from: data)
    }

    // Metadata can change between boots. Disk writes also require the VM's exclusive lock.
    @discardableResult
    package func update(_ machine: Machine, replacing original: Machine) throws -> Bool {
        let folder = directory(original)
        let edit = open(folder.appending(path: ".settings.lock").path,
                        O_RDWR | O_CREAT | O_EXLOCK | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard edit >= 0 else { throw VMError("Cannot lock settings. Try again.") }
        defer { close(edit) }
        guard machine.id == original.id, try stored(original) == original else {
            throw VMError("Settings changed elsewhere. Reopen the machine and try again.")
        }
        try machine.check()
        guard machine.disk >= original.disk else { throw VMError("Cannot shrink a virtual disk.") }
        let running = try runtime(original) != nil
        let lock = running ? nil : try MachineLock(folder)
        defer { withExtendedLifetime(lock) {} }
        if running {
            guard machine.disk == original.disk else { throw VMError("Stop the VM before growing its disk.") }
        } else {
            _ = try configuration(machine)
        }
        let data = try JSONEncoder().encode(machine)
        if machine.disk > original.disk { try growDisk(folder.appending(path: "Disk.img"), to: machine.disk) }
        try data.write(to: folder.appending(path: "Machine.json"), options: .atomic)
        return running
    }
}
