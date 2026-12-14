import Foundation
import VMCore

enum CloudSeed {
    static func create(script: String, id: UUID) throws -> URL {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        let data = root.appending(path: "data")
        let iso = root.appending(path: "Seed.iso")
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try files.createDirectory(at: data, withIntermediateDirectories: false)
            let userData = script.hasPrefix("#!") || script.hasPrefix("#cloud-config") ? script : "#!/bin/sh\nset -e\n" + script
            try Data(userData.utf8).write(to: data.appending(path: "user-data"))
            try Data("instance-id: kernest-\(id)\n".utf8).write(to: data.appending(path: "meta-data"))
            let tool = Process()
            tool.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            tool.arguments = ["makehybrid", "-quiet", "-iso", "-joliet", "-default-volume-name", "CIDATA", "-o", iso.path, data.path]
            try tool.run()
            tool.waitUntilExit()
            guard tool.terminationStatus == 0, files.fileExists(atPath: iso.path) else {
                throw VMError("Cannot create cloud-init seed.")
            }
            return iso
        } catch {
            try? files.removeItem(at: root)
            throw error
        }
    }
}
