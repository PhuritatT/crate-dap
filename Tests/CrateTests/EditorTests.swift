import Combine
import Foundation

extension TestFolders {
    @MainActor private func testRedirectedExport() async throws {
        let original = copies.appendingPathComponent("Original", isDirectory: true)
        let target = original.appendingPathComponent("Player", isDirectory: true)
        let songs = target.appendingPathComponent("Music", isDirectory: true)
        let other = copies.appendingPathComponent("Unrelated", isDirectory: true)
        let redirected = other.appendingPathComponent("Player", isDirectory: true)
        try fm.createDirectory(at: songs, withIntermediateDirectories: true)
        try fm.createDirectory(at: redirected, withIntermediateDirectories: true)
        try fm.copyItem(at: sourceSong, to: songs.appendingPathComponent("Fixture.flac"))
        let editor = MixEditor()
        await editor.open(target, at: copies.appendingPathComponent("TestCache"))
        guard let selected = editor.snapshot?.source, editor.canExport && editor.connected else {
            throw CheckFailure("Expected the selected card to be ready before it changes")
        }
        editor.name = "Keep Private"
        try fm.moveItem(at: original, to: copies.appendingPathComponent("Detached"))
        try fm.createSymbolicLink(at: original, withDestinationURL: other)
        try check(!selected.available && editor.connected, "Card changed between connection checks")
        await editor.save(to: .card(selected))
        try check(
            try fm.contentsOfDirectory(atPath: redirected.path).isEmpty,
            "Card export must never write to a redirected destination")
        try check(editor.feedback?.text.contains("changed") == true, "Explain the failed card check")
    }

    @MainActor func testEditor() async throws {
        try await testRedirectedExport()
        let editor = MixEditor()
        try check(!editor.canExport && editor.sourceLabel == "No folder selected", "Empty state")
        await editor.load(from: empty.appendingPathComponent("absent"))
        try check(editor.library == nil && editor.feedback == nil, "Absent cache is normal first run")
        await editor.load(from: empty.appendingPathComponent("changed.flac"))
        try check(
            editor.library == nil && editor.feedback?.text.contains("saved index") == true,
            "Unreadable index recovery")
        editor.openDemo()
        try check(editor.isDemo && editor.rows.count == 18 && !editor.canExport, "Sample data never exports")
        await editor.save(to: .copy(copies))
        try check(
            !fm.fileExists(atPath: copies.appendingPathComponent("Morning Groove.m3u8").path), "No demo output")
        let start = editor.rows
        for field in SortField.allCases {
            editor.sort(by: field)
            try check(editor.preview.sort == field && editor.preview.ascending, "Column sort")
            editor.sort(by: field)
            try check(!editor.preview.ascending, "Reverse sort")
        }
        editor.shuffle()
        try check(
            editor.rows != editor.previous?.rows && Set(editor.rows) == Set(start), "Shuffle reorders only")
        editor.selected = editor.rows[0].id
        let chosen = editor.picked!
        editor.remove(chosen)
        try check(
            !editor.rows.contains(chosen) && editor.selected != nil
                && editor.feedback?.text.contains("mix only") == true, "Removing from mix preserves selection")
        editor.undo()
        try check(editor.picked == chosen && editor.rows.count == 18, "Undo restores mix and selection")
        editor.draft.count = "no"
        editor.generate()
        try check(editor.pending && editor.rows.count == 18, "Invalid draft never replaces preview")
        editor.revert()
        editor.draft.query = "no matching title"
        await editor.apply()
        try check(editor.rows.isEmpty && !editor.canExport, "Empty mix")
        editor.reset()
        editor.draft.prompt = "เพลงเบา ๆ ตอนฝนตก 4 เพลง"
        try check(editor.needsPrompt, "New request")
        await editor.apply()
        try check(
            editor.rows.count == 4 && editor.draft.energy == 0.22 && !editor.pending,
            "Apply Thai prompt without network")
        editor.similar(chosen)
        try check(editor.draft.seed == chosen && editor.picked == chosen, "Find similar")
        for preset in MixPreset.allCases {
            editor.choosePreset(preset)
            try check(
                editor.name == preset.rawValue && editor.draft.energy == preset.energy && !editor.pending,
                "Preset applies immediately")
        }
        editor.selectUnique()
        try check(
            editor.rows.count == 18 && editor.name == "Unique Songs" && editor.summary.contains("6 artists"),
            "Unique preset")
        await editor.open(empty, at: cache)
        try check(editor.isDemo && editor.rows.count == 18, "Failed switch keeps current mix")
        await editor.open(music, at: cache)
        try check(
            !editor.isDemo && editor.sourceLabel == "Pocket" && editor.connected && editor.canExport,
            "Open selected fixture library")
        editor.selectUnique()
        try check(editor.rows.count == 2, "Unique counts recordings")
        editor.sort(by: .title)
        editor.remove(editor.rows.last!)
        let kept = editor.rows
        editor.draft.genre = "Jazz"
        await editor.rescan(force: true)
        try check(
            editor.rows == kept && editor.pending && editor.draft.genre == "Jazz",
            "Rescan preserves draft, exclusions and order")
        editor.revert()
        let loaded = try source
        editor.name = "Card Only"
        await editor.save(to: .copy(player))
        try check(
            !fm.fileExists(atPath: player.appendingPathComponent("Card Only.m3u8").path),
            "Save on Mac cannot bypass validation at the selected card root")
        await editor.save(to: .card(try LibrarySource(empty)))
        try check(
            editor.feedback?.text == "Reconnect your player."
                && !fm.fileExists(atPath: empty.appendingPathComponent("Card Only.m3u8").path),
            "Never accept another library as the card")
        editor.name = "Working Set"
        await editor.save(to: .card(loaded))
        try check(editor.feedback?.text == "Saved Working Set.m3u8", "Player export")
        await editor.save(to: .card(loaded))
        try check(editor.feedback?.text.contains("already exists") == true, "Collision recovery")
        editor.name = "Inside Music"
        await editor.save(to: .copy(music))
        try check(
            !fm.fileExists(atPath: music.appendingPathComponent("Inside Music.m3u8").path),
            "Reject misplaced relative playlists")
        editor.name = "Second"
        await editor.previewImport(music)
        try check(
            editor.importing == nil && editor.feedback?.text.contains("outside") == true, "No self-import")
        await editor.previewImport(empty)
        try check(editor.importing?.entries.isEmpty == true, "No changes")
        editor.dismissImport()
        try silenceFLAC(empty.appendingPathComponent("Evening.flac"), bits: 24, count: 19000)
        await editor.previewImport(empty)
        try check(editor.importing?.entries.count == 1, "Review before writing")
        await editor.applyImport()
        try check(
            editor.snapshot?.tracks.count == 4 && editor.rows == kept && editor.importing == nil,
            "Refresh after explicit confirmation")
        try check(try Storage.restore(at: index).tracks.count == 4, "Only chosen cache updated")
        editor.remove(kept[0])
        await editor.rescan()
        try check(editor.rows.isEmpty && editor.picked == nil, "Preserve intentional empty list")
        let moved = player.deletingLastPathComponent().appendingPathComponent("Disconnected")
        try fm.moveItem(at: player, to: moved)
        await editor.checkConnection()
        try check(!editor.connected, "Detect disconnect")
        let offline = MixEditor()
        await offline.load(from: index)
        try check(
            offline.snapshot?.tracks.count == 4 && !offline.connected && offline.canExport, "Browse offline")
        await offline.save(to: .card(loaded))
        try check(offline.feedback?.text == "Reconnect your player.", "Disconnected card export blocked")
        await offline.save(to: .copy(copies))
        try check(offline.feedback?.text == "Saved My Mix.m3u8", "Save local playlist for later")
        try rejects("Missing player must fail") { try offline.snapshot!.source.check() }
        try fm.moveItem(at: moved, to: player)
        await offline.checkConnection()
        try check(offline.connected, "Reconnect same folder identity")
        let replaced = offline.rows.first(where: { $0.path.hasSuffix("Evening.flac") })!
        try Data([0, 1]).write(to: music.appendingPathComponent("Evening.flac"))
        try rejects("Detect stale track") {
            _ = try Storage.export([replaced], name: "Bad", to: player, on: source)
        }
        try rejects("Detect stale corrected copy") {
            _ = try MetadataCopy.save(
                track: replaced, from: source, fields: ["title": "New"], cover: nil, destination: copies)
        }
        offline.name = "Stale track"
        await offline.save(to: .card(loaded))
        try check(offline.feedback?.text.contains("Rescan") == true, "Show export error")
        await offline.rescan()
        try check(offline.feedback?.text.contains("no longer match") == true, "Report removed tracks")

        // Simulate the connection monitor reporting offline after a copy starts.
        let pending = empty.appendingPathComponent("Pending")
        try fm.createDirectory(at: pending, withIntermediateDirectories: true)
        try silenceFLAC(pending.appendingPathComponent("Offline.flac"), bits: 16, count: 9301)
        await offline.previewImport(pending)
        try check(offline.importing?.entries.count == 1, "Ready to test post-copy refresh")
        let connection = offline.$activity.sink { activity in
            if activity == "Copying…" { offline.connected = false }
        }
        await offline.applyImport()
        connection.cancel()
        try check(
            fm.fileExists(atPath: music.appendingPathComponent("Offline.flac").path),
            "Copy finished while connection changed")
        try check(
            offline.feedback?.text.contains("Copied 1") == true
                && offline.feedback?.text.contains("rescan") == true,
            "Warn when a successful import could not refresh the index")
        await offline.checkConnection()
        await offline.previewImport(pending)
        try check(
            offline.importing == nil && offline.feedback?.text.contains("changed since") == true,
            "Do not offer another import against a stale index")
        await offline.rescan()
        await offline.previewImport(pending)
        try check(offline.importing?.entries.isEmpty == true, "Recovered index recognizes completed copy")
    }
}
