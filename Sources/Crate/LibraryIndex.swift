import CryptoKit
import Foundation

struct ScanNote: Codable, Hashable, Sendable {
    let path: String
    let reason: String
}

struct Snapshot: Codable, Sendable {
    let source: LibrarySource
    let tracks: [Track]
    let skipped: [ScanNote]
    let scannedAt: Date
    let inventory: Data
    var verifiedCount: Int { tracks.filter(\.integrityMD5).count }
}

enum RecordingChoice {
    static func normalize(_ text: String) -> String {
        text.folding(options: [.widthInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func mark(_ tracks: [Track]) -> [Track] {
        func digital(_ t: Track) -> Bool {
            let name = normalize(t.path + " " + t.album)
            return !name.contains("vinyl") && !name.contains("レコード")
                && !name.split(whereSeparator: { !$0.isLetter }).contains("lp")
        }
        func version(_ t: Track) -> String {
            let name = normalize(t.title + " " + t.album)
            let words = Set(name.split(whereSeparator: { !$0.isLetter }).map(String.init))
            return [
                "live", "acoustic", "remix", "instrumental", "demo", "karaoke", "unplugged", "ライブ", "アコースティック",
                "リミックス",
            ]
            .filter { words.contains($0) || (!$0.utf8.allSatisfy { $0 < 128 } && name.contains($0)) }.joined(
                separator: " ")
        }
        func titleKey(_ t: Track) -> [String] {
            let title = normalize(t.title).replacingOccurrences(
                of:
                    #"\s*(?:[\[(]|[-–—])\s*(?:\d{4}\s*)?(?:remaster(?:ed)?|vinyl|digital)(?:\s*(?:version|\d{4}))?\s*[\])]?$"#,
                with: "", options: .regularExpression)
            return [normalize(t.artist), title, version(t)]
        }
        let isDigital = tracks.map(digital)
        let order = tracks.indices.sorted { a, b in
            let x = tracks[a]
            let y = tracks[b]
            if isDigital[a] != isDigital[b] { return isDigital[a] }
            if x.bitDepth != y.bitDepth { return x.bitDepth > y.bitDepth }
            if x.sampleRate != y.sampleRate { return x.sampleRate > y.sampleRate }
            if x.missing.count != y.missing.count { return x.missing.count < y.missing.count }
            return x.path < y.path
        }
        var result = tracks
        var audio = Set<String>()
        var durations = [[String]: [Int]]()
        for i in order {
            let t = tracks[i]
            let key = titleKey(t)
            let sameAudio = t.pcmKey.map { !audio.insert($0).inserted } ?? false
            let known =
                t.artist != "Unknown Artist" && !t.missing.contains("title") && !t.missing.contains("artist")
            let alternate = known && durations[key, default: []].contains { abs($0 - t.seconds) <= 2 }
            result[i].preferred = !sameAudio && !alternate
            if known && result[i].preferred { durations[key, default: []].append(t.seconds) }
        }
        return result
    }
}

enum Storage {
    static let folder = URL.applicationSupportDirectory.appendingPathComponent("Crate DAP", isDirectory: true)
    static let index = folder.appendingPathComponent("Library.json")
    static let coreTags = ["title", "artist", "album", "tracknumber", "genre", "date"]
    typealias Progress = @Sendable (Int, Int) -> Void

    static func files(under root: URL) throws -> ([URL], [ScanNote]) {
        _ = try SafePaths.ordinary(root, directory: true)
        var failed = false
        guard
            let walker = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in
                    failed = true
                    return false
                })
        else { throw Issue.problem("Cannot read the selected folder.") }
        var files: [URL] = []
        var notes: [ScanNote] = []
        for case let p as URL in walker {
            try Task.checkCancellation()
            let attrs = try p.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if attrs.isSymbolicLink == true {
                walker.skipDescendants()
                continue
            }
            guard attrs.isRegularFile == true else { continue }
            let ext = p.pathExtension.lowercased()
            if ["bc!", "part", "crdownload", "download", "partial"].contains(ext) {
                notes.append(ScanNote(path: p.lastPathComponent, reason: "Unfinished download"))
            } else if ext == "flac" {
                files.append(p)
            }
        }
        guard !failed else {
            throw Issue.problem("Some folders could not be read. The previous index is unchanged.")
        }
        return (files.sorted { $0.path < $1.path }, notes)
    }

    // Include skipped FLACs, since an incomplete file can finish between scan and import.
    static func inventory(of files: [URL]) throws -> Data {
        var digest = SHA256()
        for file in files {
            try Task.checkCancellation()
            let stamp = try SafePaths.stamp(file)
            digest.update(data: Data((file.path + "\0" + stamp + "\0").utf8))
        }
        return Data(digest.finalize())
    }

    static func restore(at index: URL = index) throws -> Snapshot {
        guard try SafePaths.ordinary(index).st_size <= 128 * 1024 * 1024 else {
            throw Issue.problem("Index too large.")
        }
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: index))
        _ = try Library(rows: snapshot.tracks)
        return snapshot
    }

    static func inspect(_ file: URL, relative: String, artwork: URL?) throws -> Track {
        let stamp = try SafePaths.stamp(file)
        let info = try FLACReader.read(file)
        let audio = try AudioAnalysis.inspect(
            file, expectedFrames: info.sampleCount, bits: info.bitsPerSample, expectedMD5: info.pcmMD5)
        guard try SafePaths.stamp(file) == stamp, info.sampleRate > 0, audio.frames > 0 else {
            throw Issue.problem("File changed or contains no samples.")
        }
        let tags = info.tags
        var coverKey: String?
        if let data = info.cover, let art = artwork {
            let key = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            let url = art.appendingPathComponent(key)
            if !FileManager.default.fileExists(atPath: url.path) {
                try data.write(to: url, options: .withoutOverwriting)
            }
            guard try SafePaths.ordinary(url).st_size == Int64(data.count) else {
                throw Issue.problem("Invalid cached artwork.")
            }
            coverKey = key
        }
        let missing = coreTags.filter { tags[$0] == nil } + (info.cover == nil ? ["cover"] : [])
        let result = Track(
            path: relative, title: tags["title"] ?? file.deletingPathExtension().lastPathComponent,
            artist: tags["artist"] ?? tags["albumartist"] ?? "Unknown Artist",
            album: tags["album"] ?? "Unknown Album",
            genre: tags["genre"] ?? "Unknown", stamp: stamp,
            seconds: Int(audio.frames / UInt64(info.sampleRate)),
            features: audio.features, preferred: true, pcmKey: audio.pcmDigest, missing: missing,
            sampleRate: info.sampleRate,
            bitDepth: info.bitsPerSample, integrityMD5: info.pcmMD5 != nil, artworkKey: coverKey)
        guard result.safe else { throw Issue.problem("Invalid track metadata.") }
        return result
    }

    static func scan(
        _ source: LibrarySource, at location: URL = folder, force: Bool = false,
        progress: Progress = { _, _ in }
    ) throws -> Snapshot {
        try source.check()
        let fm = FileManager.default
        let art = location.appendingPathComponent("Artwork", isDirectory: true)
        try fm.createDirectory(at: location, withIntermediateDirectories: true)
        _ = try SafePaths.ordinary(location, directory: true)
        try fm.createDirectory(at: art, withIntermediateDirectories: true)
        _ = try SafePaths.ordinary(art, directory: true)
        let destination = location.appendingPathComponent("Library.json")
        var previous = [String: Track]()
        if !force, let old = try? restore(at: destination), old.source == source {
            previous = Dictionary(uniqueKeysWithValues: old.tracks.map { ($0.path, $0) })
        }
        var (entries, skipped) = try files(under: source.music)
        let baseline = try inventory(of: entries)
        var rows = [Track]()
        for (i, url) in entries.enumerated() {
            try Task.checkCancellation()
            do {
                let path = try SafePaths.relative(url, root: source.root)
                let checked = try SafePaths.child(path, of: source.root)
                if let row = previous[path], row.stamp == (try SafePaths.stamp(checked)),
                    row.artworkKey.map({ fm.fileExists(atPath: art.appendingPathComponent($0).path) }) ?? true
                {
                    rows.append(row)
                } else {
                    rows.append(try inspect(checked, relative: path, artwork: art))
                }
            } catch is CancellationError { throw CancellationError() } catch {
                skipped.append(.init(path: url.lastPathComponent, reason: error.localizedDescription))
            }
            progress(i + 1, entries.count)
        }
        guard !rows.isEmpty else {
            throw Issue.problem(
                entries.isEmpty
                    ? "No finished FLAC files found inside Music."
                    : "None of the \(entries.count) FLAC files could be verified. \(skipped.last?.reason ?? "")"
            )
        }
        let snapshot = Snapshot(
            source: source, tracks: RecordingChoice.mark(rows), skipped: skipped, scannedAt: Date(),
            inventory: baseline)
        _ = try Library(rows: snapshot.tracks)
        try source.check()
        try Task.checkCancellation()
        let data = try JSONEncoder().encode(snapshot)
        guard data.count <= 128 * 1024 * 1024 else { throw Issue.problem("Index too large.") }
        try data.write(to: destination, options: .atomic)
        return snapshot
    }

    static func validName(_ name: String) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let forbidden = CharacterSet(charactersIn: #"/:\*?"<>|"#).union(.controlCharacters)
        return !clean.isEmpty && clean.utf8.count <= 120 && !clean.hasPrefix(".") && !clean.hasSuffix(".")
            && name.rangeOfCharacter(from: forbidden) == nil && !name.contains(where: { $0.isNewline })
    }

    static func export(_ rows: [Track], name: String, to folder: URL, on source: LibrarySource? = nil) throws
        -> URL
    {
        guard validName(name), !rows.isEmpty, rows.allSatisfy(\.safe) else {
            throw Issue.problem("Check the playlist name and selected tracks.")
        }
        let identity = try Fingerprint(folder)
        if let source {
            try source.check()
            guard identity == source.identity else { throw Issue.problem("Wrong player selected.") }
            for song in rows {
                let url = try SafePaths.child(song.path, of: source.root)
                guard try SafePaths.stamp(url) == song.stamp else {
                    throw Issue.problem("Music changed. Rescan and try again.")
                }
            }
        }
        let filename = name.trimmingCharacters(in: .whitespacesAndNewlines) + ".m3u8"
        let data = Data(("#EXTM3U\n" + rows.map(\.path).joined(separator: "\n") + "\n").utf8)
        try NewFile.write(data, to: filename, in: folder, identity: identity)
        let target = folder.appendingPathComponent(filename)
        guard try Data(contentsOf: target) == data else { throw Issue.problem("Playlist verification failed.") }
        return target
    }
}
