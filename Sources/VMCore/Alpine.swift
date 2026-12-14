import Foundation
import CryptoKit

/// Read the virtual ARM64 ISO record from Alpine's release index. Reject unfamiliar
/// filenames and checksums before using a value in a local path.
struct AlpineRelease {
    let filename: String
    let sha256: String

    init(index: String) throws {
        for block in index.components(separatedBy: "\n-\n") {
            func field(_ key: String) -> String? {
                block.split(separator: "\n")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .first { $0.hasPrefix(key + ": ") }
                    .map { String($0.dropFirst(key.count + 2)) }
            }
            guard field("flavor") == "alpine-virt",
                  let file = field("file"),
                  file.wholeMatch(of: #/alpine-virt-[0-9]+\.[0-9]+\.[0-9]+-aarch64\.iso/#) != nil,
                  let digest = field("sha256"), digest.wholeMatch(of: #/[a-f0-9]{64}/#) != nil else { continue }
            filename = file
            sha256 = digest
            return
        }
        throw VMError("No ARM64 virtual ISO was found in Alpine’s stable release index.")
    }

    func verify(_ url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == sha256
    }
}

public func alpineISO(in folder: URL) async throws -> URL {
    let base = URL(string: "https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/aarch64/")!
    let session = URLSession.shared
    let (data, response) = try await session.data(from: base.appending(path: "latest-releases.yaml"))
    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
        throw VMError("Alpine’s release server is unavailable. Retry or select a local ISO.")
    }
    let release = try AlpineRelease(index: String(decoding: data, as: UTF8.self))
    let target = folder.appending(path: release.filename)
    let files = FileManager.default
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    if files.fileExists(atPath: target.path), try release.verify(target) { return target }
    let (temp, download) = try await session.download(from: base.appending(path: release.filename))
    defer { try? files.removeItem(at: temp) }
    guard (download as? HTTPURLResponse)?.statusCode == 200, try release.verify(temp) else {
        throw VMError("The Alpine ISO failed SHA-256 verification. Retry the download.")
    }
    if files.fileExists(atPath: target.path) {
        _ = try files.replaceItemAt(target, withItemAt: temp)
    } else {
        try files.moveItem(at: temp, to: target)
    }
    return target
}
