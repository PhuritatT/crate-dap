import AppKit
import SwiftUI

/// Exercise the real native hierarchy in an offscreen window, without UI automation permissions.
@MainActor private func capture<V: View>(
    _ page: V, _ name: String, _ directory: URL, _ width: Int = 1160,
    _ height: Int = 780, dark: Bool = false
) throws {
    let rect = NSRect(x: 0, y: 0, width: width, height: height)
    let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer {
        window.orderOut(nil)
        window.close()
    }
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let host = NSHostingView(
        rootView: page.frame(width: rect.width, height: rect.height)
            .background(Ink.paper).environment(\.colorScheme, dark ? .dark : .light))
    host.frame = rect
    window.contentView = host
    window.setContentSize(rect.size)
    window.setFrameOrigin(NSPoint(x: -8000, y: -8000))
    window.orderFrontRegardless()
    host.layoutSubtreeIfNeeded()
    window.display()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.27))
    host.layoutSubtreeIfNeeded()
    guard host.frame.size == rect.size,
        let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)
    else { throw CheckFailure("Incorrect screen size for \(name)") }
    host.cacheDisplay(in: host.bounds, to: image)
    guard let data = image.representation(using: .png, properties: [:]), data.count > 3000 else {
        throw CheckFailure("Blank preview \(name)")
    }
    try data.write(to: directory.appendingPathComponent(name + ".png"), options: .withoutOverwriting)
}

@MainActor func renderScreens(_ directory: URL, fixtures: TestFolders) async throws {
    let editor = MixEditor()
    func studio(_ name: String, _ w: Int = 1160, _ h: Int = 780, _ dark: Bool = false) throws {
        try capture(Studio(editor: editor, live: false), name, directory, w, h, dark: dark)
    }
    try studio("welcome")
    editor.feedback = .failure("Choose a folder containing Music.")
    try studio("welcome-small", 850, 610, true)
    editor.activity = "Opening library…"
    try studio("loading", 850, 610)
    editor.activity = nil
    editor.openDemo()
    try studio("studio")
    try studio("studio-dark", 1280, 800, true)
    try studio("compact", 850, 610, true)
    editor.draft.artists = ["Marble Signals", "Brass Orchard"]
    editor.generate()
    try studio("two-covers", 935, 685)
    editor.reset()
    editor.draft.count = "7000"
    try studio("bad-count", 850, 610)
    editor.revert()
    editor.draft.artists.insert("Marble Signals")
    editor.draft.prompt = "Morning groove 12 songs"
    editor.draft.useEnergy = true
    editor.draft.reference = "Sidewalk Radio · Brass Orchard"
    editor.name = "Coffee before midnight / 朝のセレクション / แสงแรกของวัน"
    try studio("pending", 850, 610)
    editor.revert()
    editor.draft.query = "Nothing matches"
    editor.generate()
    try studio("empty", 940, 680)
    editor.reset()
    editor.similar(editor.rows[0])
    editor.sort(by: .artist)
    try studio("sorted", 1000, 730, true)
    let collection = try Library(
        rows: (0..<35).map { song("Test \($0)", path: "track-\($0)", artist: "Artist \($0)") })
    editor.install(collection)
    editor.activity = "Scanning…"
    try studio("large-library")
    editor.activity = nil
    await editor.open(fixtures.player, at: fixtures.cache)
    guard let state = editor.snapshot, let track = state.tracks.first(where: { !$0.missing.isEmpty }) else {
        throw CheckFailure("Expected library with editable metadata")
    }
    editor.selectUnique()
    try studio("library", 850, 610)
    editor.feedback = .saved(URL(fileURLWithPath: "/Example.m3u8"))
    try studio("saved")
    editor.connected = false
    editor.feedback = .failure("Reconnect your player to export here.")
    try studio("offline", 850, 610, true)
    try check(LibraryReport.startingSection(for: state) == .tags, "Open the actionable report first")
    try capture(LibraryReport(snapshot: state, connected: true), "report", directory, 700, 530)
    var alternate = song("One", path: "second")
    alternate.preferred = false
    let recording = song("One", path: "first")
    let sections: [(LibraryReport.Section, [Track], [ScanNote])] = [
        (.skipped, [recording], state.skipped), (.alternate, [recording, alternate], []),
        (.all, [recording], []),
    ]
    for (section, songs, notes) in sections {
        let sample = Snapshot(
            source: state.source, tracks: songs, skipped: notes, scannedAt: state.scannedAt,
            inventory: state.inventory)
        try check(LibraryReport.startingSection(for: sample) == section, "Choose the relevant report")
        try capture(
            LibraryReport(snapshot: sample, connected: false), "report-\(section.rawValue)", directory, 700, 530
        )
    }
    try capture(
        CorrectionView(track: track, source: state.source), "corrections", directory, 510, 505, dark: true)
    try capture(NoteList(notes: state.skipped), "skipped", directory, 520, 330)
    try capture(ScanProgress(editor: editor), "checking", directory, 690, 400)
    editor.connected = true
    try silenceFLAC(fixtures.inbox.appendingPathComponent("New track.flac"), bits: 16, count: 9100)
    let plan = try ImportPlan.make(from: fixtures.inbox, to: state)
    try check(plan.entries.count == 1, "Display an actionable import preview")
    try capture(ImportPreview(plan: plan, editor: editor), "import", directory, 670, 496, dark: true)
    let noChanges = try ImportPlan.make(from: fixtures.empty, to: state)
    try capture(ImportPreview(plan: noChanges, editor: editor), "no-change", directory, 670, 496)
    let library = try SampleLibrary.library()
    func explore(_ name: String, _ finder: FinderModel) throws {
        try capture(
            Explore(finder: finder, suggested: ["Example"], library: library, onUse: { _ in }), name, directory,
            775, 530)
    }
    try explore("discover", FinderModel(query: "Brass Orchard"))
    let records = FinderModel(query: "Brass Orchard")
    records.submit(related: false, albums: { _ in [testAlbum] })
    try await untilIdle(records)
    try explore("catalogue", records)
    let suggestions = FinderModel(query: "Brass Orchard")
    suggestions.submit(related: true, suggest: { _ in ["A", "B"] })
    try await untilIdle(suggestions)
    try explore("related", suggestions)
    let failure = FinderModel(query: "Brass Orchard")
    failure.submit(related: false, albums: { _ in throw Issue.problem("Offline") })
    try await untilIdle(failure)
    try explore("disconnected", failure)
    let busy = FinderModel(query: "A")
    busy.submit(
        related: false,
        albums: { _ in
            try await Task.sleep(for: .seconds(1))
            return []
        })
    try explore("searching", busy)
    busy.invalidate()
}
