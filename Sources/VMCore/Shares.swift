import Foundation
import Virtualization

public struct SharedFolder: Codable, Equatable, Identifiable {
    public let id: UUID
    public let url: URL
    public var name: String
    public var readOnly: Bool

    public init(url: URL, readOnly: Bool = true) {
        id = UUID()
        self.url = url.standardizedFileURL.resolvingSymlinksInPath()
        self.name = VZMultipleDirectoryShare.canonicalizedName(from: self.url.lastPathComponent) ?? "Shared"
        self.readOnly = readOnly
    }
}

extension Machine {
    // A missing key in older Machine.json files means no host access.
    public var sharedFolders: [SharedFolder] {
        get { shares ?? [] }
        set { shares = newValue.isEmpty ? nil : newValue }
    }

    public static let linuxMount = "mkdir -p /mnt/host && mount -t virtiofs kernest /mnt/host"

    func checkShares() throws {
        var names = Set<String>()
        var ids = Set<UUID>()
        for folder in sharedFolders {
            try VZMultipleDirectoryShare.validateName(folder.name)
            guard names.insert(folder.name.lowercased()).inserted, ids.insert(folder.id).inserted else {
                throw VMError("Use a different guest name for each shared folder.")
            }
            let path = folder.url.path
            let files = FileManager.default
            var isDirectory: ObjCBool = false
            guard folder.url.isFileURL, files.fileExists(atPath: path, isDirectory: &isDirectory),
                  isDirectory.boolValue, files.isReadableFile(atPath: path),
                  folder.readOnly || files.isWritableFile(atPath: path) else {
                throw VMError("Cannot access shared folder \(path). Check its permissions or remove it in Settings.")
            }
        }
    }

    func sharingDevices() -> [VZDirectorySharingDeviceConfiguration] {
        guard !sharedFolders.isEmpty else { return [] }
        let tag = guest == .linux ? "kernest" : VZVirtioFileSystemDeviceConfiguration.macOSGuestAutomountTag
        let device = VZVirtioFileSystemDeviceConfiguration(tag: tag)
        let folders = sharedFolders.map { ($0.name, VZSharedDirectory(url: $0.url, readOnly: $0.readOnly)) }
        device.share = VZMultipleDirectoryShare(directories: Dictionary(uniqueKeysWithValues: folders))
        return [device]
    }
}
