import Foundation
import VMCore
import Provisioning

struct Options {
    var args: [String] = []
    var resources = Resources()
    var iso: URL?
    var eject = false
    var rename: String?
    var hasChanges = false

    init(_ command: String, _ arguments: ArraySlice<String>) throws {
        var allowed: Set<String> = ["--cpus", "--memory", "--disk", "--network"]
        if command == "create" || command == "edit" { allowed.insert("--iso") }
        if command == "edit" { allowed.formUnion(["--eject", "--name"]) }
        var tokens = arguments.makeIterator()
        while let token = tokens.next() {
            guard token.hasPrefix("-") else { args.append(token); continue }
            let key = token == "--cpu" ? "--cpus" : token
            guard allowed.remove(key) != nil else { throw VMError("Unknown or repeated option '\(key)'.") }
            hasChanges = true
            if key == "--eject" { eject = true; continue }
            guard let value = tokens.next(), !value.hasPrefix("--") else { throw VMError("Missing value for \(key).") }
            switch key {
            case "--cpus": resources.cpus = try Resources.number(value, field: "cpus")
            case "--memory": resources.memory = try Resources.number(value, field: "memory")
            case "--disk": resources.disk = try Resources.number(value, field: "disk")
            case "--network": resources.network = try Resources.networkEnabled(value)
            case "--name": rename = value
            case "--iso": iso = URL(fileURLWithPath: value).standardizedFileURL
            default: break
            }
        }
        if eject && iso != nil { throw VMError("Choose --iso or --eject.") }
        guard args.count == (command == "import" ? 2 : 1), command != "edit" || hasChanges else {
            throw VMError(try CLI.commandHelp(command, usageOnly: true))
        }
    }

    func apply(to machine: inout Machine) throws {
        resources.apply(to: &machine)
        if let rename { machine.name = rename }
        if let iso { machine.iso = iso }
        if eject { machine.iso = nil }
        try machine.check()
    }
}

extension CLI {
    @MainActor static func configure(_ command: String, _ arguments: ArraySlice<String>) async throws {
        let options = try Options(command, arguments)
        let key = options.args[0]
        if command == "edit" || command == "start" {
            let original = try library.resolve(key)
            var machine = original
            if options.hasChanges {
                if command == "start", try library.runtime(original) != nil { throw VMError("VM already running.") }
                try options.apply(to: &machine)
                let running = try library.update(machine, replacing: original)
                print(running ? "Saved for next boot." : "Saved \(machine.name).")
            }
            if command == "start" { try start(machine) }
            return
        }
        var machine = Machine(.linux, name: key)
        if command == "import" {
            let disk = URL(fileURLWithPath: options.args[1]).standardizedFileURL
            machine.disk = try Library.rawCapacity(disk)
            try options.apply(to: &machine)
            machine = try await library.importLinux(machine, disk: disk)
        } else {
            try options.apply(to: &machine)
            if machine.iso == nil { machine.iso = try await alpineISO(in: library.mediaFolder) }
            machine = try await library.create(machine)
        }
        print("Created \(machine.name) (\(machine.id))")
    }

    static func info(_ machine: Machine) {
        print("""
        Name      \(machine.name)
        UUID      \(machine.id)
        Guest     \(machine.guest.rawValue)
        CPUs      \(machine.cpus)
        Memory    \(machine.memory) GiB
        Disk      \(machine.disk) GiB
        Network   \(machine.network ? "NAT" : "Off")
        ISO       \(machine.iso?.path ?? "-")
        """)
        if let path = machine.project { print("Project   \(path.path)") }
        for share in machine.sharedFolders {
            print("Share     \(share.name)  \(share.readOnly ? "ro" : "rw")  \(share.url.path)")
        }
    }

    @MainActor static func project(_ command: String, _ arguments: ArraySlice<String>) async throws {
        var args = Array(arguments)
        let force = command == "halt" && args.contains("--force")
        if force { args.removeAll { $0 == "--force" } }
        if let first = args.first, ["-f", "--file"].contains(first), args.count == 2 { args.removeFirst() }
        guard args.count <= 1, args.first?.hasPrefix("-") != true else {
            throw VMError(try commandHelp(command, usageOnly: true))
        }
        let files = FileManager.default
        let fallback = !files.fileExists(atPath: "kernest.yaml") && files.fileExists(atPath: "kernest.yml")
            ? "kernest.yml" : "kernest.yaml"
        let file = URL(fileURLWithPath: args.first ?? fallback).standardizedFileURL.resolvingSymlinksInPath()
        switch command {
        case "init":
            try Data(Project.template.utf8).write(to: file, options: .withoutOverwriting)
            print("Created \(file.lastPathComponent)")
        case "halt":
            let matches = try library.load().machines.filter { $0.project == file }
            guard matches.count == 1, let machine = matches.first else { throw VMError("Expected one machine for \(file.path).") }
            try await stop(machine, force: force)
        case "validate":
            let config = try Project(file: file)
            let existing = try library.load().machines.first { $0.project == config.file }
            _ = try config.draft(existing: existing)
            print("Valid · \(config.name)")
        default:
            let machine = try await Project(file: file).prepare(in: library)
            if try library.runtime(machine) == nil { try start(machine) }
            else { print("\(machine.name) is already running.") }
        }
    }
}
