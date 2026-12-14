import Foundation
import VMCore

@main struct CLI {
    static let commands = [
        ("list", "List virtual machines"),
        ("status [name|uuid]", "Show one or all VM states"),
        ("start <name|uuid>", "Start a headless VM"),
        ("stop [--force] <name|uuid>", "Shut down a VM"),
        ("import <name> <disk>", "Copy a raw ARM64 Linux disk"),
        ("help [command]", "Show command help")
    ]

    static var help: String {
        let width = (commands.map { $0.0.count }.max() ?? 0) + 3
        let rows = commands.map { usage, summary in
            "  " + usage.padding(toLength: width, withPad: " ", startingAt: 0) + summary
        }
        return "Usage\n  kernest <command> [options]\n\nCommands\n" + rows.joined(separator: "\n")
    }

    static func commandHelp(_ command: String, usageOnly: Bool = false) throws -> String {
        guard let (usage, summary) = commands.first(where: { $0.0.prefix(while: { $0 != " " }) == command }) else {
            throw VMError("Unknown command '\(command)'. Try 'kernest help'.")
        }
        if usageOnly { return "Try 'kernest \(usage)'." }
        let option = command == "stop" ? "\n\n  --force   Cut power immediately (risk of data loss)" : ""
        return "\(summary)\n\n  kernest \(usage)\(option)"
    }

    static let library = ProcessInfo.processInfo.environment["KERNEST_LIBRARY"].map {
        Library(root: URL(fileURLWithPath: $0, isDirectory: true))
    } ?? Library()

    @MainActor static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        let worker = args.first == "_worker"
        do {
            guard let command = args.first else { print(help); return }
            if command == "-h" || command == "--help" { print(help); return }
            if args.dropFirst().contains(where: { $0 == "-h" || $0 == "--help" }) {
                print(try commandHelp(command))
                return
            }
            switch (command, args.count) {
            case ("help", 1): print(help)
            case ("help", 2): print(try commandHelp(args[1]))
            case ("list", 1), ("status", 1):
                let result = try library.load()
                for error in result.errors { fputs("Warning: \(error)\n", stderr) }
                if result.machines.isEmpty && command == "status" {
                    print("No virtual machines.")
                    return
                }
                print("UUID\tSTATE\tOWNER\tOS\tNAME")
                for machine in result.machines { try show(machine) }
            case ("status", 2): try show(library.resolve(args[1]))
            case ("import", 3):
                let disk = URL(fileURLWithPath: args[2]).standardizedFileURL
                let machine = try await library.importLinux(name: args[1], disk: disk)
                print("Imported \(machine.name) (\(machine.id))")
            case ("start", 2): try start(library.resolve(args[1]))
            case ("_worker", 2): try await run(library.resolve(args[1]))
            case ("stop", 2) where args[1] != "--force": try await stop(library.resolve(args[1]), force: false)
            case ("stop", 3) where args[1] == "--force" || args[2] == "--force":
                try await stop(library.resolve(args[1] == "--force" ? args[2] : args[1]), force: true)
            default: throw VMError(try commandHelp(command, usageOnly: true))
            }
        } catch {
            if worker { print(error.localizedDescription) }
            else { fputs("kernest: \(error.localizedDescription)\n", stderr) }
            exit(1)
        }
    }

    static func show(_ machine: Machine) throws {
        let run = try library.runtime(machine)
        let owner = run.map { $0.headless ? "CLI" : "GUI" } ?? "-"
        print([machine.id.uuidString, run?.phase ?? "Stopped", owner, machine.guest.rawValue,
               machine.name].joined(separator: "\t"))
    }

    static func start(_ machine: Machine) throws {
        let process = Process()
        guard let executable = Bundle.main.executableURL else { throw VMError("Cannot locate kernest.") }
        process.executableURL = executable
        process.arguments = ["_worker", machine.id.uuidString]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let handshake = Pipe()
        process.standardOutput = handshake
        try process.run()
        // The worker closes stdout after startup.
        let result = String(decoding: handshake.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard result == "ready" else { throw VMError(result.isEmpty ? "Headless worker exited during startup." : result) }
        print("Started \(machine.name) headless (\(machine.id))")
    }

    @MainActor static func run(_ machine: Machine) async throws {
        signal(SIGHUP, SIG_IGN)
        let session = Session(machine, library: library)
        session.start(headless: true)
        while session.phase == .starting { try await Task.sleep(for: .milliseconds(50)) }
        guard session.phase == .running else { throw VMError(session.error ?? "VM did not start.") }
        print("ready")
        fflush(stdout)
        fclose(stdout)
        while session.active { try await Task.sleep(for: .milliseconds(250)) }
    }

    static func stop(_ machine: Machine, force: Bool) async throws {
        guard let run = try library.runtime(machine) else {
            print("\(machine.name) is already stopped.")
            return
        }
        guard force || run.phase != "Paused" else {
            throw VMError("Resume the paused VM before shutdown or use --force to cut power.")
        }
        try run.requestStop(force: force)
        for _ in 0..<150 {
            try await Task.sleep(for: .milliseconds(200))
            if try library.runtime(machine)?.id != run.id {
                print("Stopped \(machine.name)")
                return
            }
        }
        throw VMError("Still running after 30 seconds. Check the guest or use stop --force to cut power.")
    }
}
