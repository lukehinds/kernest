import CryptoKit
import Foundation
import VMCore
import Yams

private struct Fields {
    let values: [String: Node]

    init(_ node: Node, allowed: Set<String>) throws {
        guard let mapping = node.mapping else { throw VMError("Expected a YAML mapping.") }
        var result: [String: Node] = [:]
        for (key, value) in mapping {
            guard let name = key.scalar?.string else { throw VMError("Expected a key name.") }
            guard allowed.contains(name) else { throw VMError("Unknown YAML key '\(name)'.") }
            guard result[name] == nil else { throw VMError("Duplicate YAML key '\(name)'.") }
            result[name] = value
        }
        values = result
    }

    func text(_ key: String) throws -> String? {
        guard let node = values[key] else { return nil }
        guard let value = node.scalar?.string, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw VMError("Expected a value for '\(key)'.")
        }
        return value
    }

    func required(_ key: String) throws -> String {
        guard let value = try text(key) else { throw VMError("Missing YAML key '\(key)'.") }
        return value
    }
}

package struct Project {
    package static let template = """
    name: dev
    image: alpine
    cpus: 2
    memory: 2GiB
    disk: 12GiB
    network: nat

    """

    package let file: URL
    package let name: String
    private let image: URL?
    private let resources: Resources
    private let shares: [SharedFolder]?
    private let script: String?
    private var raw: Bool { image != nil && image?.pathExtension.lowercased() != "iso" }
    private var digest: String? {
        script.map { SHA256.hash(data: Data($0.utf8)).map { String(format: "%02x", $0) }.joined() }
    }

    package init(file: URL) throws {
        self.file = file.standardizedFileURL.resolvingSymlinksInPath()
        let base = self.file.deletingLastPathComponent()
        func local(_ path: String) -> URL {
            URL(fileURLWithPath: (path as NSString).expandingTildeInPath, relativeTo: base).standardizedFileURL.absoluteURL
        }
        guard let yaml = try compose(yaml: String(contentsOf: file, encoding: .utf8)) else {
            throw VMError("Empty project file.")
        }
        let fields = try Fields(yaml, allowed: ["name", "image", "cpus", "memory", "disk", "network", "shares", "provision"])
        name = try fields.required("name")
        let source = try fields.required("image")
        image = source == "alpine" ? nil : local(source)
        var options = Resources()
        options.cpus = try fields.text("cpus").map { try Resources.number($0, field: "cpus") }
        options.memory = try fields.text("memory").map { try Resources.number($0, field: "memory") }
        options.disk = try fields.text("disk").map { try Resources.number($0, field: "disk") }
        options.network = try fields.text("network").map(Resources.networkEnabled)
        resources = options
        if let node = fields.values["shares"] {
            guard let list = node.sequence else { throw VMError("Expected a list of shares.") }
            shares = try list.map { item in
                let share = try Fields(item, allowed: ["path", "name", "readOnly"])
                var folder = SharedFolder(url: local(try share.required("path")))
                if let name = try share.text("name") { folder.name = name }
                if let value = try share.text("readOnly") {
                    guard let flag = Bool(value.lowercased()) else { throw VMError("readOnly must be true or false.") }
                    folder.readOnly = flag
                }
                return folder
            }
        } else { shares = nil }
        script = try fields.text("provision")
        if script != nil && !raw { throw VMError("Provisioning requires a raw Linux image with cloud-init.") }
    }

    package func draft(existing: Machine? = nil) throws -> Machine {
        var machine = existing ?? Machine(.linux, name: name)
        let source = image?.path ?? "alpine"
        if let existing {
            guard existing.project == file, existing.sourceImage == source, existing.seedDigest == digest else {
                throw VMError("Image and first-boot script are fixed. Use a new project file to change them.")
            }
        } else {
            machine.project = file
            machine.sourceImage = source
            machine.seedDigest = digest
            if let image, raw {
                machine.disk = try Library.rawCapacity(image)
            } else {
                machine.iso = image
            }
        }
        machine.name = name
        resources.apply(to: &machine)
        if let shares {
            machine.sharedFolders = shares.map { share in
                var result = machine.sharedFolders.first { $0.url == share.url && $0.name == share.name } ?? share
                result.readOnly = share.readOnly
                return result
            }
        }
        try machine.check()
        if let existing, machine.disk < existing.disk { throw VMError("Cannot shrink a virtual disk.") }
        if existing == nil, let image, raw, machine.disk < (try Library.rawCapacity(image)) {
            throw VMError("Disk is smaller than the source image.")
        }
        return machine
    }

    @MainActor
    package func prepare(in library: Library) async throws -> Machine {
        try FileManager.default.createDirectory(at: library.root, withIntermediateDirectories: true)
        let lock = open(library.root.appending(path: ".up.lock").path,
                        O_CREAT | O_EXLOCK | O_NONBLOCK | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw VMError("Cannot lock the library for provisioning.") }
        defer { close(lock) }

        let machines = try library.load().machines
        let matches = machines.filter { $0.project == file }
        guard matches.count < 2 else { throw VMError("Multiple machines reference this project.") }
        guard !machines.contains(where: { $0.project != file && $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw VMError("Another machine uses '\(name)'. Choose a unique project name.")
        }
        var machine = try draft(existing: matches.first)
        if let previous = matches.first {
            if machine != previous {
                guard try library.runtime(previous) == nil else { throw VMError("Halt the VM before applying YAML changes.") }
                try library.update(machine, replacing: previous)
            }
            return machine
        }
        if let image, raw {
            let seed = try script.map { try CloudSeed.create(script: $0, id: machine.id) }
            defer { if let seed { try? FileManager.default.removeItem(at: seed.deletingLastPathComponent()) } }
            return try await library.importLinux(machine, disk: image, seed: seed)
        }
        if image == nil { machine.iso = try await alpineISO(in: library.mediaFolder) }
        return try await library.create(machine)
    }
}
