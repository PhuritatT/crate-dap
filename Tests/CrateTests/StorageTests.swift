import CryptoKit
import Foundation

/// Every file is created under a new per-run root. No mounted drive, real library or user cache.
struct TestFolders {
    let player, music, cache, inbox, copies, empty, sourceSong, newSong, index: URL
    var source: LibrarySource { get throws { try LibrarySource(player) } }
    let fm = FileManager.default
    let png = Data(
        base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC")!
    init(_ root: URL) throws {
        player = root.appendingPathComponent("Pocket", isDirectory: true)
        music = player.appendingPathComponent("Music", isDirectory: true)
        cache = root.appendingPathComponent("Index", isDirectory: true)
        index = cache.appendingPathComponent("Library.json")
        inbox = root.appendingPathComponent("Inbox", isDirectory: true)
        copies = root.appendingPathComponent("Edited", isDirectory: true)
        empty = root.appendingPathComponent("Empty", isDirectory: true)
        sourceSong = music.appendingPathComponent("เช้า.flac")
        newSong = inbox.appendingPathComponent("音/午後.FLAC")
        for dir in [music, empty, copies, newSong.deletingLastPathComponent()] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try silenceFLAC(sourceSong, bits: 16)
        // AVAudioFile may choose a CAF container for an uppercase extension.
        let encoded = root.appendingPathComponent("native.flac")
        try silenceFLAC(encoded, bits: 24, count: 12000)
        try fm.moveItem(at: encoded, to: newSong)
        try check(try FLACReader.read(newSong).sampleCount == 12000, "Uppercase file contains native FLAC")
        try fm.copyItem(at: sourceSong, to: inbox.appendingPathComponent("same.flac"))
        try fm.copyItem(at: sourceSong, to: inbox.appendingPathComponent("เช้า.flac"))
        for path in ["broken.flac", "unfinished.flac.bc!", "readme", "._alias.flac"] {
            try Data([0, 1]).write(to: music.appendingPathComponent(path))
        }
        try fm.createSymbolicLink(at: music.appendingPathComponent("link.flac"), withDestinationURL: newSong)
        try fm.createSymbolicLink(at: music.appendingPathComponent("linked"), withDestinationURL: inbox)
    }
    func testStorage() throws {
        let card = try source
        try check(
            try LibrarySource(music) == card && card.available && card.name == "Pocket",
            "Music picker resolves to player")
        try rejects("A folder without Music should be rejected") { _ = try LibrarySource(empty) }
        try rejects("Remote library rejected") { _ = try LibrarySource(URL(string: "https://example.org")!) }
        try rejects("Require local descendants") { _ = try SafePaths.relative(newSong, root: music) }
        try rejects("Links should not resolve") { _ = try SafePaths.child("link.flac", of: music) }
        try rejects("Reject injection") { _ = try SafePaths.child("../bad", of: music) }
        for bad in [
            "", "/absolute", "a//b", "a/../b", ".hidden", "a\\b", "a\nx", "a\u{2028}#EXTINF:42", "a\0z",
        ] {
            try check(SafePaths.components(bad) == nil, "Reject unsafe components")
        }
        try check(Storage.validName(" เซ็ตเช้า 音 ") && Storage.validName("🎶"), "Support multilingual names")
        for bad in [
            "", ".hidden", "  ", "ends.", "name:one", "file\n#EXTINF", "back\\slash", "/", "a|b", "*",
            "\u{2028}", String(repeating: "a", count: 121),
        ] {
            try check(!Storage.validName(bad), "Reject invalid playlist name")
        }
        let original = try Data(contentsOf: sourceSong)
        let first = try Storage.scan(card, at: cache)
        try check(
            first.tracks.count == 1 && first.skipped.count == 2,
            "Only finished FLACs and two actionable warnings")
        let track = first.tracks[0]
        try check(
            track.path == "Music/เช้า.flac" && track.title == "เช้า" && track.bitDepth == 16
                && first.verifiedCount == 1, "Header and fallback title")
        try check(
            track.missing == Storage.coreTags + ["cover"] && track.artist == "Unknown Artist",
            "Missing tag report")
        try check(try Storage.restore(at: index).tracks == [track], "Index round trip")
        try check(try Storage.scan(card, at: cache).tracks == [track], "Unchanged scan")
        let noTracks = empty.appendingPathComponent("Music", isDirectory: true)
        try fm.createDirectory(at: noTracks, withIntermediateDirectories: true)
        let prior = try Data(contentsOf: index)
        try rejects("Empty scan must preserve index") { _ = try Storage.scan(LibrarySource(empty), at: cache) }
        try Data([0]).write(to: noTracks.appendingPathComponent("x.flac"))
        try rejects("Corrupt-only scan must preserve index") {
            _ = try Storage.scan(LibrarySource(empty), at: cache)
        }
        try check(try Data(contentsOf: index) == prior, "Index preserved on failure")
        let exported = try Storage.export([track], name: " 初日 ", to: player, on: card)
        let m3u = Data("#EXTM3U\nMusic/เช้า.flac\n".utf8)
        try check(
            try Data(contentsOf: exported) == m3u && exported.lastPathComponent == "初日.m3u8",
            "Exact UTF-8 relative path")
        try rejects("No overwrite") { _ = try Storage.export([track], name: "初日", to: player, on: card) }
        try rejects("Reject wrong destination") {
            _ = try Storage.export([track], name: "Mix", to: copies, on: card)
        }
        try rejects("Export cannot be empty") { _ = try Storage.export([], name: "Empty", to: player) }
        try check(try Data(contentsOf: exported) == m3u, "Collision preserved old playlist")
        try rejects("No output traversal") {
            try NewFile.write(Data(), to: "other/file", in: player, identity: card.identity)
        }
        try rejects("Replaced output directory") {
            try NewFile.write(Data(), to: "other", in: copies, identity: card.identity)
        }
        try rejects("Staged bytes must verify") {
            try NewFile.publish("changed", in: player, identity: card.identity, digest: Data()) {
                try $0.write(contentsOf: m3u)
            }
        }
        try check(
            try fm.contentsOfDirectory(atPath: player.path).sorted() == ["Music", "初日.m3u8"],
            "No staging files or unknown exports")
        let cover = empty.appendingPathComponent("art.png")
        try png.write(to: cover)
        let tags = [
            "artist": "Brass Orchard", "album": "Sidewalk Radio", "title": "เช้า", "tracknumber": "1",
            "date": "2026", "genre": "Pop",
        ]
        try rejects("Corrected copy must be outside library") {
            _ = try MetadataCopy.save(track: track, from: card, fields: tags, cover: cover, destination: music)
        }
        let corrected = try MetadataCopy.save(
            track: track, from: card, fields: tags, cover: cover, destination: copies)
        let info = try FLACReader.read(corrected)
        try check(info.tags["artist"] == "Brass Orchard" && info.cover == png, "Preserve original image data")
        try check(try Data(contentsOf: sourceSong) == original, "Tag correction never edits original")
        try rejects("Do not overwrite corrected files") {
            _ = try MetadataCopy.save(track: track, from: card, fields: tags, cover: cover, destination: copies)
        }
        try fm.copyItem(at: corrected, to: music.appendingPathComponent("Digital.flac"))
        let full = try Storage.scan(card, at: cache, force: true)
        try check(
            full.tracks.count == 2 && full.tracks.filter(\.preferred).count == 1,
            "Identical decoded samples detected across tags")
        guard let covered = full.tracks.first(where: { $0.artist == "Brass Orchard" }),
            let art = ArtworkIndex(root: cache).cover(covered)
        else { throw CheckFailure("Expected a cached cover") }
        try check(
            try Data(contentsOf: art) == png && covered.missing.isEmpty && covered.pcmKey == track.pcmKey,
            "Lossless cache and PCM match")
        try rejects("Reject overlap") { _ = try ImportPlan.make(from: music, to: full) }
        try rejects("Reject enclosing directory") {
            _ = try ImportPlan.make(from: player.deletingLastPathComponent(), to: full)
        }
        try Data([0]).write(to: inbox.appendingPathComponent("x.part"))
        try Data([0]).write(to: inbox.appendingPathComponent("bad?.flac"))
        let plan = try ImportPlan.make(from: inbox, to: full)
        try check(
            plan.entries.map(\.id) == ["音/午後.FLAC"] && plan.skipped.count == 4,
            "Exclude duplicate, collision, invalid and partial")
        try check(
            try plan.bytes == SafePaths.ordinary(newSong).st_size
                && !fm.fileExists(atPath: music.appendingPathComponent("音").path), "Preview is read only")
        let fromElsewhere = music.appendingPathComponent("Added elsewhere.flac")
        try fm.copyItem(at: newSong, to: fromElsewhere)
        try rejects("New FLAC since scan requires a fresh preview") {
            _ = try ImportPlan.make(from: inbox, to: full)
        }
        try rejects("Prevent copying a duplicate added after preview") { _ = try plan.copyNew() }
        try check(!fm.fileExists(atPath: music.appendingPathComponent("音/午後.FLAC").path), "No stale transfer")
        let added = try Storage.scan(card, at: cache)
        try check(
            try ImportPlan.make(from: inbox, to: added).entries.isEmpty, "Rescan recognizes new duplicate")
        try fm.moveItem(at: fromElsewhere, to: copies.appendingPathComponent("Elsewhere.flac"))
        try rejects("Removed FLAC cannot suppress an import") {
            _ = try ImportPlan.make(from: inbox, to: added)
        }
        try check(try plan.copyNew() == 1, "Copy the single new file")
        try check(
            try Data(contentsOf: music.appendingPathComponent("音/午後.FLAC")) == Data(contentsOf: newSong),
            "Exact transfer")
        try rejects("Stale preview cannot overwrite") { _ = try plan.copyNew() }
        let after = try Storage.scan(card, at: cache)
        try check(
            after.tracks.count == 3 && after.tracks.filter(\.preferred).count == 2,
            "Rescan includes imported FLAC")
        try check(try ImportPlan.make(from: inbox, to: after).entries.isEmpty, "Repeated import is idempotent")
        let linkedTrack = inbox.appendingPathComponent("linked")
        try fm.createDirectory(at: linkedTrack, withIntermediateDirectories: true)
        try silenceFLAC(linkedTrack.appendingPathComponent("next.flac"), bits: 24, count: 12200)
        let linkedPreview = try ImportPlan.make(from: inbox, to: after)
        try check(
            linkedPreview.entries.isEmpty && linkedPreview.skipped.contains(where: { $0.path == "next.flac" }),
            "Skip a destination link during preview")
        let late = inbox.appendingPathComponent("Late")
        try fm.createDirectory(at: late, withIntermediateDirectories: true)
        try silenceFLAC(late.appendingPathComponent("next.flac"), bits: 16, count: 12100)
        let linkPlan = try ImportPlan.make(from: inbox, to: after)
        try check(linkPlan.entries.map(\.relative) == ["Late/next.flac"], "One eligible nested file")
        try fm.createSymbolicLink(at: music.appendingPathComponent("Late"), withDestinationURL: inbox)
        try rejects("Destination symlink rejected") { _ = try linkPlan.copyNew() }
        try check(!fm.fileExists(atPath: inbox.appendingPathComponent("next.flac").path), "No symlink write")
        let extra = empty.appendingPathComponent("changed.flac")
        try silenceFLAC(extra, bits: 16, count: 12001)
        let stale = try ImportPlan.make(from: empty, to: after)
        try check(stale.entries.count == 1, "One incoming song")
        try Data([0, 1]).write(to: extra)
        try rejects("Changed source must fail") { _ = try stale.copyNew() }
        try check(
            !fm.fileExists(atPath: music.appendingPathComponent("changed.flac").path),
            "Changed source never copied")
        try check(try Data(contentsOf: sourceSong) == original, "Original bytes unchanged after all writes")
    }
}
