import Foundation
import Virtualization
import VMCore

@main struct Smoke {
    static func checkCLI(_ library: Library, machine: Machine, alpine: Bool) async throws {
        func cli(_ args: [String], expectSuccess: Bool = true) throws -> String {
            let tool = Process()
            tool.executableURL = URL(fileURLWithPath: "./kernest")
            tool.arguments = args
            tool.environment = ProcessInfo.processInfo.environment.merging(["KERNEST_LIBRARY": library.root.path]) { _, new in new }
            let pipe = Pipe()
            tool.standardOutput = pipe
            tool.standardError = pipe
            try tool.run()
            let result = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            tool.waitUntilExit()
            print(result, terminator: "")
            guard (tool.terminationStatus == 0) == expectSuccess else { throw VMError("Unexpected result from \(args)") }
            return result
        }
        let id = machine.id.uuidString
        guard try cli(["help", "stop"]) == cli(["stop", "--help"]),
              try cli(["stop", "--force"], expectSuccess: false).contains("kernest stop") else {
            throw VMError("Unexpected CLI help")
        }
        _ = try cli(["start", machine.name, "--cpus", "2", "--memory", "2GiB"])
        defer {
            if (try? library.runtime(machine)) != nil { _ = try? cli(["stop", "--force", id]) }
        }
        guard try cli(["status"]).contains("Running\tCLI"),
              try cli(["status", id]).contains("Running\tCLI") else { throw VMError("Headless VM unavailable") }
        _ = try cli(["start", id], expectSuccess: false)
        _ = try cli(["stop", "--force", id])
        guard try cli(["list"]).contains("Stopped") else { throw VMError("Headless VM still running") }
        if let iso = machine.iso {
            _ = try cli(["create", "ISO test", "--iso", iso.path, "--cpu", "2", "--memory", "2", "--disk", "6"])
            _ = try cli(["edit", "ISO test", "--eject", "--name", "Installed"])
            let installed = try library.resolve("Installed")
            guard installed.iso == nil, installed.cpus == 2, installed.memory == 2, installed.disk == 6 else {
                throw VMError("ISO creation or editing failed")
            }
        }
        if alpine {
            _ = try cli(["start", id])
            try await Task.sleep(for: .seconds(12))
            do {
                _ = try cli(["stop", machine.name])
            } catch {
                // Live images may not have a service to handle power-button events.
                guard try library.runtime(machine)?.phase == "Shutting down" else { throw error }
                print("Guest ignored the shutdown request. Stopping the disposable VM.")
                _ = try cli(["stop", "--force", id])
            }
        }

        // Exercise import without downloading a second distribution. This is
        // a partition table fixture, not a bootable guest operating system.
        let fixture = library.root.appending(path: "fixture.raw")
        var sector = Data(count: 512)
        sector[450] = 0xef
        sector[454] = 1
        sector[458] = 255
        sector[510] = 0x55
        sector[511] = 0xaa
        try sector.write(to: fixture)
        let file = try FileHandle(forWritingTo: fixture)
        try file.truncate(atOffset: 16 * 1024 * 1024)
        try file.close()
        _ = try cli(["import", "Imported disk", fixture.path, "--memory", "2GiB", "--cpus", "2"])
        let imported = try library.resolve("Imported disk")
        let copy = library.directory(imported).appending(path: "Disk.img")
        guard imported.iso == nil, FileManager.default.contentsEqual(atPath: fixture.path, andPath: copy.path) else {
            throw VMError("Imported raw image differs from source")
        }
        let yaml = library.root.appending(path: "kernest.yaml")
        try Data("""
        name: project
        image: fixture.raw
        cpus: 2
        memory: 2GiB
        disk: 2GiB
        network: off
        provision: |
          echo ready
        """.utf8).write(to: yaml)
        _ = try cli(["validate", yaml.path])
        _ = try cli(["up", yaml.path])
        let created = try library.resolve("project")
        defer {
            if (try? library.runtime(created)) != nil { _ = try? cli(["stop", "--force", created.id.uuidString]) }
        }
        _ = try cli(["up", yaml.path])
        _ = try cli(["edit", "project", "--memory", "3", "--network", "nat"])
        _ = try cli(["edit", "project", "--disk", "4"], expectSuccess: false)
        _ = try cli(["halt", yaml.path, "--force"])
        _ = try cli(["edit", "project", "--disk", "3"])
        _ = try cli(["edit", "project", "--disk", "2"], expectSuccess: false)
        let edited = try library.resolve("project")
        let disk = library.directory(edited).appending(path: "Disk.img")
        let size = try disk.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard created.id == edited.id, created.memory == 2, edited.memory == 3,
              !created.network, edited.network, size == Int(3 * gib) else {
            throw VMError("Project configuration did not persist")
        }
        print("Project reuse, next-boot settings and disk growth passed")
    }

    // Alpine's ARM EFI menu selects a UART. Point just the disposable test
    // image at VirtIO instead, keeping the ISO's file offsets unchanged.
    static func enableVirtioConsole(onTemporaryISO image: URL) throws {
        var bytes = try Data(contentsOf: image)
        let uart = Data("console=ttyAMA0".utf8)
        let virtio = Data("console=hvc0   ".utf8)
        guard let menu = bytes.range(of: Data("/boot/vmlinuz-virt ".utf8)),
              let range = bytes.range(of: uart, in: menu.upperBound..<min(bytes.count, menu.upperBound + 512)) else {
            throw VMError("Alpine EFI menu has changed. Check its serial console settings.")
        }
        bytes.replaceSubrange(range, with: virtio)
        try bytes.write(to: image, options: .atomic)
    }

    @MainActor static func main() async {
        do {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            let library = Library(root: root)
            defer { try? FileManager.default.removeItem(at: root) }
            var draft = Machine(.linux, name: "Smoke")
            draft.cpus = 2
            draft.memory = 2
            draft.disk = 8
            let shared = root.appending(path: "Host")
            let outputDir = root.appending(path: "Output")
            for directory in [shared, outputDir] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            try Data("kernest".utf8).write(to: shared.appending(path: "probe"))
            draft.sharedFolders = [SharedFolder(url: shared), SharedFolder(url: outputDir, readOnly: false)]
            let input = CommandLine.arguments.dropFirst().first ?? ""
            if input.isEmpty {
                let image = try await alpineISO(in: root.appending(path: "Media"))
                try enableVirtioConsole(onTemporaryISO: image)
                draft.iso = image
            } else {
                draft.iso = URL(fileURLWithPath: input)
            }
            print("Using", draft.iso!.lastPathComponent)
            var machine = try await library.create(draft)
            guard try library.load().machines == [machine] else { throw VMError("Round trip failed") }
            let boot = try library.configuration(machine)
            let serial = VZVirtioConsoleDeviceSerialPortConfiguration()
            let log = root.appending(path: "boot.log")
            let inputPipe = Pipe()
            try Data().write(to: log)
            serial.attachment = VZFileHandleSerialPortAttachment(fileHandleForReading: inputPipe.fileHandleForReading,
                                                                fileHandleForWriting: try FileHandle(forWritingTo: log))
            boot.serialPorts = [serial]
            try boot.validate()
            let vm = VZVirtualMachine(configuration: boot)
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                vm.start { c.resume(with: $0) }
            }
            print("Started VM")
            if input.isEmpty {
                var output = ""
                for _ in 0..<60 {
                    try await Task.sleep(for: .seconds(1))
                    output = String(decoding: try Data(contentsOf: log), as: UTF8.self)
                    if output.contains("login:") { break }
                }
                print("Serial output:", output.suffix(400))
                guard output.contains("login:") else {
                    throw VMError("No Alpine login prompt on the serial port")
                }
                let keyboard = inputPipe.fileHandleForWriting
                try keyboard.write(contentsOf: Data("root\n".utf8))
                try await Task.sleep(for: .seconds(2))
                let check = Machine.linuxMount + " && ! touch /mnt/host/Host/forbidden && cp /mnt/host/Host/probe /mnt/host/Output/result\n"
                try keyboard.write(contentsOf: Data(check.utf8))
                let result = outputDir.appending(path: "result")
                for _ in 0..<20 {
                    try await Task.sleep(for: .milliseconds(500))
                    if FileManager.default.fileExists(atPath: result.path) { break }
                }
                guard (try? Data(contentsOf: result)) == Data("kernest".utf8),
                      !FileManager.default.fileExists(atPath: shared.appending(path: "forbidden").path) else {
                    print(String(decoding: try Data(contentsOf: log), as: UTF8.self).suffix(800))
                    throw VMError("Guest share probe failed")
                }
                print("Guest verified read-only and writable host shares")
            } else {
                try await Task.sleep(for: .seconds(6))
            }
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                vm.pause { c.resume(with: $0) }
            }
            guard vm.state == .paused else { throw VMError("Pause failed") }
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                vm.resume { c.resume(with: $0) }
            }
            guard vm.state == .running else { throw VMError("Resume failed") }
            try await vm.stop()
            guard vm.state == .stopped else { throw VMError("Stop failed") }
            try await checkCLI(library, machine: machine, alpine: input.isEmpty)
            machine.iso = nil
            try library.save(machine)
            let config = try library.configuration(machine)
            guard config.storageDevices.count == 1 else { throw VMError("Media still mounted") }
            print("Pause, resume, stop and disk-only configuration passed")
        } catch {
            fputs("Smoke test failed: \(error)\n", stderr)
            exit(1)
        }
    }
}
