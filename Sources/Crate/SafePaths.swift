import CryptoKit
import Darwin
import Foundation

enum SafePaths {
    static func components(_ path: String) -> [String]? {
        let parts = path.components(separatedBy: "/")
        guard path.utf8.count < 4096, parts.count < 100,
            parts.allSatisfy({ part in
                !part.isEmpty && !part.hasPrefix(".") && !part.contains("\\")
                    && !part.contains(where: { $0.isNewline })
                    && part.rangeOfCharacter(from: .controlCharacters) == nil
            })
        else { return nil }
        return parts
    }

    static func ordinary(_ url: URL, directory: Bool = false) throws -> stat {
        var value = stat()
        guard url.isFileURL, lstat(url.path, &value) == 0,
            value.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG)
        else { throw Issue.problem("Missing or unsafe item: \(url.lastPathComponent)") }
        return value
    }

    static func stamp(_ file: URL) throws -> String {
        let info = try ordinary(file)
        return
            "\(info.st_ino)-\(info.st_size)-\(info.st_mtimespec.tv_sec)-\(info.st_mtimespec.tv_nsec)-\(info.st_ctimespec.tv_sec)-\(info.st_ctimespec.tv_nsec)"
    }

    static func child(_ path: String, of root: URL) throws -> URL {
        guard let parts = components(path) else { throw Issue.problem("Unsafe path in the index.") }
        let volume = try ordinary(root, directory: true).st_dev
        var url = root
        for (i, part) in parts.enumerated() {
            url.appendPathComponent(part, isDirectory: i < parts.count - 1)
            guard try ordinary(url, directory: i < parts.count - 1).st_dev == volume else {
                throw Issue.problem("Cross-volume path. Choose a single music folder.")
            }
        }
        return url
    }

    static func relative(_ file: URL, root: URL) throws -> String {
        let base = root.pathComponents
        let path = file.pathComponents
        guard path.starts(with: base), path.count > base.count else {
            throw Issue.problem("Item outside the selected folder.")
        }
        let relative = path.dropFirst(base.count).joined(separator: "/")
        guard components(relative) != nil else { throw Issue.problem("Unsupported filename.") }
        return relative
    }
}

struct Fingerprint: Equatable, Codable, Sendable {
    let device: Int32
    let inode: UInt64

    init(_ directory: URL) throws {
        let s = try SafePaths.ordinary(directory, directory: true)
        device = s.st_dev
        inode = s.st_ino
    }

    func matches(_ fd: Int32) -> Bool {
        var s = stat()
        return fstat(fd, &s) == 0 && s.st_dev == device && s.st_ino == inode
    }
}

struct LibrarySource: Equatable, Codable, Sendable {
    let root: URL
    let identity: Fingerprint
    let musicIdentity: Fingerprint
    var music: URL { root.appendingPathComponent("Music", isDirectory: true) }
    var available: Bool {
        guard root.isFileURL, root.path == root.standardizedFileURL.resolvingSymlinksInPath().path else {
            return false
        }
        return (try? Fingerprint(root)) == identity && (try? Fingerprint(music)) == musicIdentity
    }
    var name: String { root.lastPathComponent }

    init(_ selection: URL) throws {
        guard selection.isFileURL else { throw Issue.problem("Select a local folder.") }
        _ = try SafePaths.ordinary(selection, directory: true)
        let folder = selection.standardizedFileURL.resolvingSymlinksInPath()
        let chosen = folder.lastPathComponent == "Music" ? folder.deletingLastPathComponent() : folder
        let dir = chosen.appendingPathComponent("Music", isDirectory: true)
        let id = try Fingerprint(chosen)
        guard let target = try? Fingerprint(dir), id.device == target.device else {
            throw Issue.problem("Choose a player or folder containing a Music subfolder.")
        }
        root = chosen
        identity = id
        musicIdentity = target
    }

    func check() throws {
        guard available else {
            throw Issue.problem("The selected library has changed or is offline. Choose it again.")
        }
    }
}

/// Create a private sibling first. Publish with RENAME_EXCL only after verifying every byte.
/// Destination components are opened relative to pinned directory descriptors.
enum NewFile {
    static func write(_ data: Data, to name: String, in folder: URL, identity: Fingerprint) throws {
        let digest = SHA256.hash(data: data)
        try publish(name, in: folder, identity: identity, digest: Data(digest)) { out in
            try out.write(contentsOf: data)
        }
    }

    static func publish(
        _ name: String, in folder: URL, identity: Fingerprint, digest: Data,
        write: (FileHandle) throws -> Void
    ) throws {
        guard SafePaths.components(name)?.count == 1, folder.isFileURL else {
            throw Issue.problem("Unsafe output path.")
        }
        let d = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard d >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(d) }
        guard identity.matches(d) else { throw Issue.problem("Destination changed.") }
        let temp = ".crate-\(UUID().uuidString).part"
        let fd = openat(d, temp, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let h = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        var published = false
        func intact() -> Bool {
            var a = stat()
            var b = stat()
            return fstat(fd, &a) == 0 && fstatat(d, temp, &b, AT_SYMLINK_NOFOLLOW) == 0 && a.st_dev == b.st_dev
                && a.st_ino == b.st_ino && a.st_nlink == 1
        }
        defer {
            if !published && intact() { _ = unlinkat(d, temp, 0) }
            close(fd)
        }
        try write(h)
        try h.synchronize()
        try h.seek(toOffset: 0)
        guard try checksum(h) == digest, intact(), try Fingerprint(folder) == identity else {
            throw Issue.problem("Verification failed. Nothing was published.")
        }
        try Task.checkCancellation()
        guard renameatx_np(d, temp, d, name, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST { throw CocoaError(.fileWriteFileExists) }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        published = true
    }

    static func checksum(_ source: FileHandle, copyTo target: FileHandle? = nil) throws -> Data {
        var hash = SHA256()
        while let bytes = try source.read(upToCount: 1 << 20), !bytes.isEmpty {
            try Task.checkCancellation()
            hash.update(data: bytes)
            try target?.write(contentsOf: bytes)
        }
        return Data(hash.finalize())
    }
}
