import Foundation
import Virtualization

public let gib: UInt64 = 1 << 30

public struct VMError: LocalizedError {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public enum Guest: String, Codable {
    case linux = "Linux"
    case mac = "macOS"

    public var diskRange: ClosedRange<Int> { (self == .mac ? 64 : 1)...1024 }
}

public struct Machine: Identifiable, Codable, Equatable {
    public let id: UUID
    public let guest: Guest
    public var name: String
    public var cpus: Int
    public var memory: Int
    public var disk: Int
    public var iso: URL?
    public var network = true
    public let address: String
    var identity: Data
    var hardware: Data?
    var shares: [SharedFolder]?
    package var project: URL?
    package var sourceImage: String?
    package var seedDigest: String?
    public internal(set) var minimumCPU = 1
    public internal(set) var minimumMemory = 1

    public init(_ guest: Guest, name: String) {
        self.id = UUID()
        self.guest = guest
        self.name = name
        cpus = min(4, Self.maxCPU)
        memory = min(guest == .linux ? 4 : 8, Self.maxMemory)
        disk = guest == .linux ? 32 : 80
        address = VZMACAddress.randomLocallyAdministered().string
        identity = guest == .linux
            ? VZGenericMachineIdentifier().dataRepresentation
            : VZMacMachineIdentifier().dataRepresentation
    }

    public static var maxCPU: Int { VZVirtualMachineConfiguration.maximumAllowedCPUCount }
    public static var maxMemory: Int { Int(VZVirtualMachineConfiguration.maximumAllowedMemorySize / gib) }

    public func check() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 80 else {
            throw VMError("Enter a name between 1 and 80 characters.")
        }
        guard cpus >= max(minimumCPU, VZVirtualMachineConfiguration.minimumAllowedCPUCount),
              cpus <= Self.maxCPU, memory >= max(minimumMemory, 1), memory <= Self.maxMemory else {
            throw VMError("Choose at least \(minimumCPU) CPU cores and \(minimumMemory) GiB of memory within this Mac’s limits.")
        }
        try checkShares()
        guard guest.diskRange.contains(disk) else { throw VMError("Disk must be between \(guest.diskRange.lowerBound) and \(guest.diskRange.upperBound) GiB.") }
        if let iso {
            guard guest == .linux, iso.isFileURL, iso.pathExtension.lowercased() == "iso",
                  FileManager.default.isReadableFile(atPath: iso.path) else {
                throw VMError("Cannot read \(iso.lastPathComponent). Choose another ISO or eject it in Settings.")
            }
            let file = iso.lastPathComponent.lowercased()
            if ["amd64", "x86_64", "x86-64", "i386"].contains(where: file.contains) {
                throw VMError("Choose an ARM64 (aarch64) ISO. Apple silicon cannot virtualize an Intel guest.")
            }
        }
    }
}

public struct Library {
    public let root: URL
    package let mediaFolder: URL
    private let files = FileManager.default

    public init() {
        let base = URL.applicationSupportDirectory.appending(path: "Kernest")
        root = base.appending(path: "Machines")
        mediaFolder = base.appending(path: "Media")
    }

    public init(root: URL) {
        self.root = root
        mediaFolder = root.appending(path: "Media")
    }

    public func directory(_ machine: Machine) -> URL {
        root.appending(path: machine.id.uuidString + ".kernest", directoryHint: .isDirectory)
    }

    public func load() throws -> (machines: [Machine], errors: [String]) {
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        var machines = [Machine]()
        var errors = [String]()
        for url in try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            where url.pathExtension == "kernest" {
            do {
                let data = try Data(contentsOf: url.appending(path: "Machine.json"))
                let machine = try JSONDecoder().decode(Machine.self, from: data)
                guard directory(machine).lastPathComponent == url.lastPathComponent,
                      try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
                    throw VMError("Machine identity does not match its folder.")
                }
                machines.append(machine)
            } catch {
                errors.append("\(url.lastPathComponent) — \(error.localizedDescription)")
            }
        }
        return (machines.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, errors)
    }

    public func save(_ machine: Machine) throws {
        try withExtendedLifetime(MachineLock(directory(machine))) {
            try machine.check()
            let url = directory(machine).appending(path: "Machine.json")
            try JSONEncoder().encode(machine).write(to: url, options: .atomic)
        }
    }

    public func trash(_ machine: Machine) throws {
        try withExtendedLifetime(MachineLock(directory(machine))) {
            try files.trashItem(at: directory(machine), resultingItemURL: nil)
        }
    }

    @MainActor
    public func create(_ draft: Machine, restore: URL? = nil,
                       installing: (Progress) -> Void = { _ in }) async throws -> Machine {
        try await provision(draft, restore: restore, rawDisk: nil, installing: installing)
    }

    package static func rawCapacity(_ disk: URL) throws -> Int {
        let values = try disk.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard ["img", "raw"].contains(disk.pathExtension.lowercased()), values.isRegularFile == true,
              values.isSymbolicLink != true, let size = values.fileSize, size > 0, size % 512 == 0 else {
            throw VMError("Choose a sector-aligned raw Linux disk (.img or .raw).")
        }
        let source = try FileHandle(forReadingFrom: disk)
        let header = try source.read(upToCount: 1024) ?? Data()
        try source.close()
        guard header.count >= 512, header[510] == 0x55, header[511] == 0xaa,
              !header.starts(with: [0x51, 0x46, 0x49, 0xfb]) else {
            throw VMError("Expected a partitioned ARM64 UEFI disk, not a filesystem or container image.")
        }
        return Int((UInt64(size) + gib - 1) / gib)
    }

    @MainActor
    package func importLinux(name: String, disk: URL) async throws -> Machine {
        var machine = Machine(.linux, name: name)
        machine.disk = try Self.rawCapacity(disk)
        return try await importLinux(machine, disk: disk)
    }

    @MainActor
    package func importLinux(_ machine: Machine, disk: URL, seed: URL? = nil) async throws -> Machine {
        let minimum = try Self.rawCapacity(disk)
        guard machine.guest == .linux, machine.disk >= minimum else {
            throw VMError("Disk must be at least \(minimum) GiB for this image.")
        }
        return try await provision(machine, restore: nil, rawDisk: disk, seed: seed) { _ in }
    }

    @MainActor
    private func provision(_ draft: Machine, restore: URL?, rawDisk: URL?, seed: URL? = nil,
                           installing: (Progress) -> Void) async throws -> Machine {
        guard VZVirtualMachine.isSupported else { throw VMError("Virtualization is unavailable on this host.") }
        var machine = draft
        try machine.check()
        let folder = directory(machine)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        var committed = false
        defer { if !committed { try? files.removeItem(at: folder) } }

        if machine.guest == .mac {
            guard let restore, restore.isFileURL else { throw VMError("Select a local IPSW restore image.") }
            let image: VZMacOSRestoreImage = try await withCheckedThrowingContinuation { continuation in
                VZMacOSRestoreImage.load(from: restore) { continuation.resume(with: $0) }
            }
            guard let requirements = image.mostFeaturefulSupportedConfiguration else {
                throw VMError("This restore image is incompatible with your Mac.")
            }
            machine.minimumCPU = requirements.minimumSupportedCPUCount
            machine.minimumMemory = Int((requirements.minimumSupportedMemorySize + gib - 1) / gib)
            try machine.check()
            machine.hardware = requirements.hardwareModel.dataRepresentation
            _ = try VZMacAuxiliaryStorage(creatingStorageAt: folder.appending(path: "AuxiliaryStorage"),
                                         hardwareModel: requirements.hardwareModel, options: [])
        } else {
            guard machine.iso != nil || rawDisk != nil else { throw VMError("Select a bootable Linux ISO.") }
            _ = try VZEFIVariableStore(creatingVariableStoreAt: folder.appending(path: "EFI"), options: [])
        }

        let disk = folder.appending(path: "Disk.img")
        if let rawDisk {
            try files.copyItem(at: rawDisk, to: disk)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: disk.path)
            if machine.disk > (try Self.rawCapacity(rawDisk)) {
                try growDisk(disk, to: machine.disk)
            }
            if let seed {
                let target = folder.appending(path: "Seed.iso")
                try files.copyItem(at: seed, to: target)
                try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            }
        } else {
            try Data().write(to: disk, options: .withoutOverwriting)
            let handle = try FileHandle(forWritingTo: disk)
            try handle.truncate(atOffset: UInt64(machine.disk) * gib)
            try handle.close()
        }

        let config = try configuration(machine)
        try Task.checkCancellation()
        if machine.guest == .mac, let restore {
            let vm = VZVirtualMachine(configuration: config)
            let installer = VZMacOSInstaller(virtualMachine: vm, restoringFromImageAt: restore)
            installing(installer.progress)
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                installer.install { continuation.resume(with: $0) }
            }
        }
        try save(machine)
        committed = true
        return machine
    }
}
