import Darwin
import Foundation

/// A plan contains only verified FLAC files from a separate folder.
/// It never creates a directory or file until the user confirms the preview.
struct ImportPlan: Sendable {
    struct Entry: Identifiable, Sendable {
        let relative: String
        let stamp: String
        let digest: Data
        let bytes: Int64
        var id: String { relative }
    }
    let from: URL
    let origin: Fingerprint
    let to: LibrarySource
    let inventory: Data
    let entries: [Entry]
    let skipped: [ScanNote]
    var bytes: Int64 { entries.reduce(0) { $0 + $1.bytes } }

    // Preview every existing path component without following links or creating folders.
    // The descriptor-based checks below run again at copy time in case the card changed.
    private static func destinationFree(_ name: String, on target: LibrarySource) throws -> Bool {
        guard let parts = SafePaths.components(name) else { return false }
        var url = target.music
        for (i, part) in parts.enumerated() {
            url.appendPathComponent(part, isDirectory: i + 1 < parts.count)
            var info = stat()
            if lstat(url.path, &info) != 0 {
                if errno == ENOENT { return true }
                throw Issue.problem("Cannot inspect import destination.")
            }
            if i + 1 == parts.count { return false }
            guard info.st_mode & S_IFMT == S_IFDIR, info.st_dev == target.musicIdentity.device else {
                throw Issue.problem("Destination crosses a link, file or volume.")
            }
        }
        return false
    }

    private static func checkLibrary(_ target: LibrarySource, inventory: Data) throws {
        try target.check()
        let (files, _) = try Storage.files(under: target.music)
        guard try Storage.inventory(of: files) == inventory else {
            throw Issue.problem("Music changed since your last scan. Check for changes and preview again.")
        }
    }

    static func make(from folder: URL, to snapshot: Snapshot, progress: Storage.Progress = { _, _ in }) throws
        -> Self
    {
        let target = snapshot.source
        try checkLibrary(target, inventory: snapshot.inventory)
        _ = try SafePaths.ordinary(folder, directory: true)
        let input = folder.standardizedFileURL.resolvingSymlinksInPath()
        guard !input.pathComponents.starts(with: target.root.pathComponents),
            !target.root.pathComponents.starts(with: input.pathComponents)
        else {
            throw Issue.problem("Choose a source folder outside your player.")
        }
        let origin = try Fingerprint(input)
        let (files, partial) = try Storage.files(under: input)
        var skipped = partial
        var recordings = Set(snapshot.tracks.compactMap(\.pcmKey))
        var paths = Set<String>()
        var entries = [Entry]()
        let unavailable = CharacterSet(charactersIn: #":*?"<>|"#)
        for (i, file) in files.enumerated() {
            defer { progress(i + 1, files.count) }
            try Task.checkCancellation()
            do {
                let name = try SafePaths.relative(file, root: input)
                guard name.rangeOfCharacter(from: unavailable) == nil,
                    name.split(separator: "/").allSatisfy({
                        !$0.hasSuffix(".") && !$0.hasSuffix(" ") && $0.utf8.count <= 240
                    })
                else { throw Issue.problem("Filename needs editing for this card.") }
                let url = try SafePaths.child(name, of: input)
                let folded = RecordingChoice.normalize(name)
                guard !paths.contains(folded), try destinationFree(name, on: target) else {
                    throw Issue.problem("Destination name is already in use.")
                }
                let track = try Storage.inspect(url, relative: "Music/" + name, artwork: nil)
                guard let pcm = track.pcmKey, !recordings.contains(pcm) else {
                    throw Issue.problem("Audio already in library or preview.")
                }
                let f = try FileHandle(forReadingFrom: url)
                defer { try? f.close() }
                let digest = try NewFile.checksum(f)
                let size = try SafePaths.ordinary(url).st_size
                guard try SafePaths.stamp(url) == track.stamp, size > 0 else {
                    throw Issue.problem("Source changed during preview.")
                }
                paths.insert(folded)
                recordings.insert(pcm)
                entries.append(.init(relative: name, stamp: track.stamp, digest: digest, bytes: size))
            } catch is CancellationError { throw CancellationError() } catch {
                skipped.append(.init(path: file.lastPathComponent, reason: error.localizedDescription))
            }
        }
        try target.check()
        guard origin == (try Fingerprint(input)) else { throw Issue.problem("Source folder changed.") }
        return Self(
            from: input, origin: origin, to: target, inventory: snapshot.inventory, entries: entries,
            skipped: skipped)
    }

    private func destination(for parts: [String]) throws -> (URL, Fingerprint) {
        var url = to.music
        var identity = to.musicIdentity
        for name in parts.dropLast() {
            let d = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard d >= 0 else { throw Issue.problem("Import folder is unavailable.") }
            defer { close(d) }
            guard identity.matches(d), mkdirat(d, name, 0o755) == 0 || errno == EEXIST else {
                throw Issue.problem("Cannot create import folder.")
            }
            let next = openat(d, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard next >= 0 else { throw Issue.problem("A destination is a link or file.") }
            defer { close(next) }
            url.appendPathComponent(name, isDirectory: true)
            identity = try Fingerprint(url)
            guard identity.device == to.musicIdentity.device, identity.matches(next) else {
                throw Issue.problem("Destination changed.")
            }
        }
        return (url, identity)
    }

    func copyNew(progress: Storage.Progress = { _, _ in }) throws -> Int {
        try Self.checkLibrary(to, inventory: inventory)
        if let free = try to.music.resourceValues(forKeys: [.volumeAvailableCapacityKey])
            .volumeAvailableCapacity,
            Int64(free) < bytes
        {
            throw Issue.problem("Not enough space on this player.")
        }
        for (i, entry) in entries.enumerated() {
            do {
                try Task.checkCancellation()
                try to.check()
                guard try Fingerprint(from) == origin,
                    let parts = SafePaths.components(entry.relative), let filename = parts.last
                else {
                    throw Issue.problem("Source changed. Preview again.")
                }
                let source = try SafePaths.child(entry.relative, of: from)
                guard try SafePaths.stamp(source) == entry.stamp else {
                    throw Issue.problem("Source changed. Preview again.")
                }
                let (folder, identity) = try destination(for: parts)
                let opened = try FileHandle(forReadingFrom: source)
                defer { try? opened.close() }
                try NewFile.publish(filename, in: folder, identity: identity, digest: entry.digest) { output in
                    guard try NewFile.checksum(opened, copyTo: output) == entry.digest,
                        try SafePaths.stamp(source) == entry.stamp
                    else {
                        throw Issue.problem("Source data changed. Preview again.")
                    }
                    try to.check()
                }
                progress(i + 1, entries.count)
            } catch {
                throw Issue.problem(
                    "Stopped after \(i) of \(entries.count) files. \(error.localizedDescription) Rescan before another import."
                )
            }
        }
        return entries.count
    }
}
