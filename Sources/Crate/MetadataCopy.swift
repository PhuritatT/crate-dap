import Foundation

/// For a user-requested export only. Never replaces a source or updates the current library.
enum MetadataCopy {

    static func save(
        track: Track, from source: LibrarySource, fields: [String: String], cover: URL?,
        destination: URL
    ) throws -> URL {
        try source.check()
        let input = try SafePaths.child(track.path, of: source.root)
        guard try SafePaths.stamp(input) == track.stamp, let expected = track.pcmKey else {
            throw Issue.problem("Rescan before editing changed music.")
        }
        let id = try Fingerprint(destination)
        let resolved = destination.standardizedFileURL.resolvingSymlinksInPath()
        guard !resolved.pathComponents.starts(with: source.root.pathComponents) else {
            throw Issue.problem("Choose a separate export folder outside this library.")
        }
        let info = try SafePaths.ordinary(input)
        guard info.st_size < FLACRepair.maxFileBytes else {
            throw Issue.problem("Choose a file smaller than 256 MiB.")
        }
        let image = try cover.map { file -> Data in
            guard try SafePaths.ordinary(file).st_size < 16 * 1024 * 1024 else {
                throw Issue.problem("Please choose cover art smaller than 16 MiB.")
            }
            return try Data(contentsOf: file)
        }
        let raw = try Data(contentsOf: input, options: .mappedIfSafe)
        let result = try FLACRepair.addingMissing(to: raw, tags: fields, cover: image)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("crate-check-\(UUID()).flac")
        try result.write(to: temp, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: temp) }
        let revised = try Storage.inspect(temp, relative: track.path, artwork: nil)
        let requested = fields.compactMap { key, value in
            value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : key
        }
        guard revised.pcmKey == expected, Set(revised.missing).isDisjoint(with: requested),
            image == nil || !revised.missing.contains("cover"), try SafePaths.stamp(input) == track.stamp
        else {
            throw Issue.problem("Could not verify metadata and original audio.")
        }
        try NewFile.write(result, to: input.lastPathComponent, in: resolved, identity: id)
        return resolved.appendingPathComponent(input.lastPathComponent)
    }
}
