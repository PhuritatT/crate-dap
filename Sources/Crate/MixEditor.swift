import Combine
import Foundation

struct MixSettings: Equatable, Sendable {
    var artists = Set<String>()
    var genre = ""
    var query = ""
    var count = "25"
    var duplicates = false
    var energy = 0.45
    var useEnergy = false
    var seed: Track?
    var prompt = ""
    var reference = ""

    var limit: Int? {
        if count == "All" { return Int.max }
        guard let n = Int(count), (1...5000).contains(n) else { return nil }
        return n
    }
    var hasBrief: Bool {
        !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !reference.isEmpty
    }

    mutating func refreshSeed(in library: Library) {
        guard let old = seed else { return }
        seed = library.tracks.first { $0.id == old.id && $0.title == old.title && $0.artist == old.artist }
    }

    func results(_ library: Library) -> [Track] {
        library.mix(
            artists: artists, genre: genre, duplicates: duplicates,
            query: query.trimmingCharacters(in: .whitespacesAndNewlines),
            energy: useEnergy ? energy : nil, seed: seed, limit: min(limit ?? 25, library.tracks.count))
    }

    mutating func merge(_ plan: MixPlan, available: [String]) {
        if let e = plan.energy {
            energy = e
            useEnergy = true
        } else {
            useEnergy = false
        }
        if let n = plan.count { count = String(n) }
        if !plan.genre.isEmpty { genre = plan.genre }
        func words(_ text: String) -> String {
            let tokens = RecordingChoice.normalize(text).split { !$0.isLetter && !$0.isNumber }
            return " " + tokens.joined(separator: " ") + " "
        }
        let phrase = words(prompt)
        let named = available.filter { artist in
            let key = words(artist)
            return key.count > 4 && phrase.contains(key)
        }
        if !named.isEmpty { artists = Set(named) }
    }
}

enum SortField: String, CaseIterable {
    case title = "Song"
    case artist = "Artist"
    case album = "Album"
    case duration = "Time"
    func precedes(_ a: Track, _ b: Track) -> Bool {
        switch self {
        case .title: return a.title.localizedStandardCompare(b.title) == .orderedAscending
        case .artist: return a.artist.localizedStandardCompare(b.artist) == .orderedAscending
        case .album: return a.album.localizedStandardCompare(b.album) == .orderedAscending
        case .duration: return a.seconds < b.seconds
        }
    }
}

struct Preview {
    var settings = MixSettings()
    var rows: [Track] = []
    var sort: SortField?
    var ascending = true
    var duration: String {
        let seconds = rows.reduce(0) { $0 + $1.seconds }
        let hours = seconds / 3600
        let minutes = seconds / 60 % 60
        if hours > 0 { return "\(hours) hr \(minutes) min" }
        if minutes > 0 { return "\(minutes) min" }
        return "\(seconds) sec"
    }
}

enum Feedback {
    case info(String)
    case failure(String)
    case saved(URL)
    var text: String {
        switch self {
        case .info(let s), .failure(let s): return s
        case .saved(let url): return "Saved \(url.lastPathComponent)"
        }
    }
}

@MainActor
final class MixEditor: ObservableObject {
    @Published var library: Library?
    @Published var art: ArtworkIndex
    @Published var draft = MixSettings() {
        didSet { if feedback != nil && draft != oldValue { feedback = nil } }
    }
    @Published var name = "My Mix" {
        didSet { if feedback != nil && oldValue != name { feedback = nil } }
    }
    @Published var selected: String? {
        didSet { if selected != oldValue, case .info = feedback { feedback = nil } }
    }
    @Published var connected: Bool
    @Published private(set) var snapshot: Snapshot?
    @Published private(set) var importing: ImportPlan?
    @Published var isDemo = false
    @Published private(set) var progress = 0.0
    private var generation = UUID()
    private var cancelAction: (() -> Void)?
    var canCancel: Bool { cancelAction != nil }
    var sourceLabel: String { isDemo ? "Sample library" : (snapshot?.source.name ?? "No folder selected") }
    func cancel() { cancelAction?() }
    func dismissImport() { importing = nil }
    func checkConnection() async {
        guard let source = snapshot?.source else { return }
        let state = await Task.detached(priority: .utility) { source.available }.value
        if snapshot?.source == source && state != connected { connected = state }
    }

    private func run<T: Sendable>(
        _ message: String,
        work: @escaping @Sendable (@escaping Storage.Progress) throws -> T
    ) async throws -> T {
        let key = UUID()
        generation = key
        progress = 0
        activity = message
        feedback = nil
        let report: Storage.Progress = { [weak self] n, total in
            guard total > 0 else { return }
            Task { @MainActor [weak self] in
                guard let self, self.generation == key else { return }
                self.progress = Double(n) / Double(total)
                self.activity = "\(message) \(n) of \(total)"
            }
        }
        let task = Task.detached(priority: .utility) { try work(report) }
        cancelAction = { task.cancel() }
        defer {
            generation = UUID()
            cancelAction = nil
            activity = nil
            progress = 0
        }
        return try await withTaskCancellationHandler(
            operation: { try await task.value }, onCancel: { task.cancel() })
    }

    @Published var activity: String?
    @Published var feedback: Feedback?
    @Published private(set) var preview = Preview()
    @Published private(set) var previous: Preview?
    private(set) var artists: [String] = []
    private(set) var genres: [String] = []
    private(set) var artistTracks: [String: [Track]] = [:]
    private var previousSelection: String?

    var rows: [Track] { preview.rows }
    var picked: Track? { rows.first { $0.id == selected } }
    var busy: Bool { activity != nil }
    var pending: Bool { draft != preview.settings }
    var needsPrompt: Bool {
        draft.hasBrief
            && (draft.prompt != preview.settings.prompt || draft.reference != preview.settings.reference)
    }
    var canExport: Bool {
        !isDemo && !pending && !busy && !rows.isEmpty && Storage.validName(name)
    }
    var summary: String {
        let n = rows.count
        let count = Set(rows.map(\.artist)).count
        return
            "\(n) \(n==1 ? "song":"songs")  ·  \(preview.duration)  ·  \(count) \(count==1 ? "artist":"artists")"
    }

    init(library: Library? = nil, connected: Bool = false, art: ArtworkIndex = ArtworkIndex()) {
        self.library = library
        self.connected = connected
        self.art = art
        if let library { install(library) }
    }

    func install(_ fresh: Library) {
        library = fresh
        artistTracks = Dictionary(grouping: fresh.tracks, by: \.artist)
        artists = artistTracks.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        genres = Set(fresh.tracks.map(\.style)).sorted()
        draft = MixSettings()
        preview = Preview(settings: draft, rows: draft.results(fresh))
        selected = rows.first?.id
        previous = nil
        feedback = nil
    }

    func load(from index: URL = Storage.index) async {
        guard library == nil && !busy else { return }
        activity = "Opening library…"
        defer { activity = nil }
        do {
            let (state, library, covers, online) = try await Task.detached(priority: .userInitiated) {
                let snapshot = try Storage.restore(at: index)
                return (
                    snapshot, try Library(rows: snapshot.tracks),
                    ArtworkIndex(root: index.deletingLastPathComponent()), snapshot.source.available
                )
            }.value
            self.snapshot = state
            art = covers
            connected = online
            install(library)
        } catch {
            if FileManager.default.fileExists(atPath: index.path) {
                feedback = .failure("Couldn’t read the saved index. Choose your music folder to rebuild it.")
            }
        }
    }

    func openDemo() {
        guard !busy else { return }
        do {
            let songs = try SampleLibrary.library()
            snapshot = nil
            connected = false
            isDemo = true
            art = ArtworkIndex()
            name = "Morning Groove"
            install(songs)
            preview.rows = songs.tracks.filter(\.preferred)
            selected = rows.first?.id
            feedback = .info("Sample titles only. Choose a folder to use your own music.")
        } catch { feedback = .failure(error.localizedDescription) }
    }

    func open(_ folder: URL, force: Bool = false, at cache: URL = Storage.folder) async {
        guard !busy else { return }
        do {
            let (next, fresh, newArt) = try await run("Checking FLACs…") { progress in
                let source = try LibrarySource(folder)
                let record = try Storage.scan(source, at: cache, force: force, progress: progress)
                return (record, try Library(rows: record.tracks), ArtworkIndex(root: cache))
            }
            let hadLibrary = snapshot?.source == next.source
            snapshot = next
            isDemo = false
            importing = nil
            connected = true
            if !hadLibrary { name = "My Mix" }
            let old = preview
            let edits = draft
            let selectedID = selected
            install(fresh)
            if hadLibrary {
                // Preserve manual order and exclusions, even for an intentionally empty mix.
                let active = old.settings
                let allowed = fresh.matching(
                    artists: active.artists, genre: active.genre, duplicates: active.duplicates,
                    query: active.query.trimmingCharacters(in: .whitespacesAndNewlines))
                let byID = Dictionary(uniqueKeysWithValues: allowed.map { ($0.id, $0) })
                preview = old
                preview.rows = old.rows.compactMap { track in
                    guard let item = byID[track.id], item.artist == track.artist, item.title == track.title
                    else { return nil }
                    return item
                }
                if let sort = old.sort {
                    preview.rows.sort { old.ascending ? sort.precedes($0, $1) : sort.precedes($1, $0) }
                }
                draft = edits
                preview.settings.refreshSeed(in: fresh)
                draft.refreshSeed(in: fresh)
                selected = preview.rows.first { $0.id == selectedID }?.id ?? preview.rows.first?.id
            }
            art = newArt
            let removed = hadLibrary ? old.rows.count - rows.count : 0
            feedback = .info(
                removed > 0
                    ? "Library updated. \(removed) no longer match this mix."
                    : "Library updated. \(fresh.tracks.count) songs, \(next.skipped.count) skipped.")
        } catch is CancellationError {
            feedback = .info("Scan stopped. Your previous library is still available.")
        } catch { feedback = .failure(error.localizedDescription) }
    }

    func rescan(force: Bool = false) async {
        guard let source = snapshot?.source, connected else { return }
        await open(source.root, force: force, at: art.folder.deletingLastPathComponent())
    }

    func previewImport(_ folder: URL) async {
        guard let state = snapshot, connected, !busy else { return }
        do {
            importing = try await run("Checking imports…") { progress in
                try ImportPlan.make(from: folder, to: state, progress: progress)
            }
        } catch is CancellationError { feedback = .info("Preview cancelled. No files copied.") } catch {
            feedback = .failure(error.localizedDescription)
        }
    }

    func applyImport() async {
        guard !busy, connected, let plan = importing, !plan.entries.isEmpty, plan.to == snapshot?.source else {
            return
        }
        importing = nil
        do {
            let n = try await run("Copying…") { progress in try plan.copyNew(progress: progress) }
            await rescan()
            let indexed = Set(snapshot?.tracks.map(\.path) ?? [])
            if case .failure(let msg) = feedback {
                feedback = .failure("Copied \(n). Index refresh failed. \(msg)")
            } else if !connected || snapshot?.inventory == plan.inventory
                || !plan.entries.allSatisfy({ indexed.contains("Music/" + $0.relative) })
            {
                feedback = .failure("Copied \(n). Reconnect and rescan to refresh your library.")
            } else {
                feedback = .info(
                    "Copied \(n) new FLAC \(n == 1 ? "file" : "files"). Your mix order has been kept.")
            }
        } catch { feedback = .failure(error.localizedDescription) }
    }

    func choosePreset(_ preset: MixPreset) {
        guard !busy, library != nil else { return }
        name = preset.rawValue
        draft = MixSettings()
        draft.useEnergy = true
        draft.energy = preset.energy
        draft.count = "24"
        generate()
    }

    func selectUnique() {
        guard !busy, let library else { return }
        remember()
        draft = MixSettings()
        name = "Unique Songs"
        let tracks = library.tracks.filter(\.preferred).sorted {
            ($0.artist, $0.title, $0.path) < ($1.artist, $1.title, $1.path)
        }
        draft.count = tracks.count > 5000 ? "All" : String(tracks.count)
        preview = Preview(settings: draft, rows: tracks)
        selected = rows.first?.id
    }

    private func remember() {
        previous = preview
        previousSelection = selected
        feedback = nil
    }

    func undo() {
        guard !busy, !pending, let last = previous else { return }
        preview = last
        draft = last.settings
        selected = previousSelection
        previous = nil
        feedback = nil
    }

    func revert() {
        draft = preview.settings
        feedback = nil
    }

    func reset() {
        draft = MixSettings()
        generate()
    }

    func generate() {
        guard let library, !busy, draft.limit != nil else { return }
        remember()
        preview = Preview(settings: draft, rows: draft.results(library))
        selected = rows.first?.id
    }

    func shuffle() {
        guard !busy, !pending, rows.count > 1 else { return }
        remember()
        preview.rows.shuffle()
        if preview.rows == previous?.rows { preview.rows.swapAt(0, 1) }
        preview.sort = nil
        selected = rows.first?.id
    }

    func apply() async {
        guard pending, !busy, library != nil, draft.limit != nil else { return }
        if needsPrompt {
            await interpret()
        } else {
            generate()
        }
    }

    func interpret() async {
        guard !busy, library != nil, draft.hasBrief, draft.limit != nil else { return }
        activity = "Creating a mix on this Mac…"
        feedback = nil
        let request =
            draft.reference.isEmpty
            ? draft.prompt
            : "Use this record only as a style and energy reference: " + draft.reference + ". " + draft.prompt
        do {
            let plan = try await MixPlan.interpret(
                request, genres: genres, modelOnly: !draft.reference.isEmpty)
            draft.merge(plan, available: artists)
            activity = nil
            generate()
            feedback = .info("Mix created on this Mac.")
        } catch {
            activity = nil
            feedback = .failure(error.localizedDescription)
        }
    }

    func similar(_ track: Track) {
        guard !pending && !busy else { return }
        draft.seed = track
        draft.artists = []
        draft.genre = ""
        draft.query = ""
        generate()
    }

    func remove(_ track: Track) {
        guard !pending && !busy, let i = rows.firstIndex(where: { $0.id == track.id }) else { return }
        remember()
        preview.rows.remove(at: i)
        if selected == track.id {
            selected = rows.isEmpty ? nil : rows[min(i, rows.count - 1)].id
        }
        feedback = .info("Removed from this mix only.")
    }

    func sort(by field: SortField) {
        guard !pending && !busy && !rows.isEmpty else { return }
        remember()
        let ascending = preview.sort == field ? !preview.ascending : true
        preview.sort = field
        preview.ascending = ascending
        preview.rows.sort { ascending ? field.precedes($0, $1) : field.precedes($1, $0) }
    }

    enum PlaylistDestination {
        case card(LibrarySource)
        case copy(URL)
    }

    func save(to destination: PlaylistDestination) async {
        guard canExport, let source = snapshot?.source else { return }
        let folder: URL
        let card: LibrarySource?
        switch destination {
        case .card(let selected):
            guard connected, selected == source else {
                feedback = .failure("Reconnect your player.")
                return
            }
            // Keep the selected identity even when its path now resolves somewhere else.
            folder = selected.root
            card = selected
        case .copy(let chosen):
            let resolved = chosen.standardizedFileURL.resolvingSymlinksInPath()
            guard !chosen.pathComponents.starts(with: source.root.pathComponents),
                !resolved.pathComponents.starts(with: source.root.pathComponents),
                (try? Fingerprint(resolved)) != source.identity
            else {
                feedback = .failure("Save a copy outside the library, or use Export to card.")
                return
            }
            folder = resolved
            card = nil
        }
        let tracks = rows
        let title = name
        feedback = nil
        activity = card != nil ? "Checking songs and exporting…" : "Saving playlist…"
        defer { activity = nil }
        do {
            let url = try await Task.detached(priority: .userInitiated) {
                try Storage.export(tracks, name: title, to: folder, on: card)
            }.value
            feedback = .saved(url)
        } catch let e as CocoaError where e.code == .fileWriteFileExists {
            feedback = .failure("That playlist already exists. Rename this mix and try again.")
        } catch {
            feedback = .failure(error.localizedDescription)
        }
    }
}
