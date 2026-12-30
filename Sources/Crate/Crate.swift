import AppKit
import SwiftUI

// The command-line tools ship the property wrapper but not SwiftUIMacros.
typealias ViewState<Value> = SwiftUI.State<Value>

#if !CRATE_TEST
    @main
    struct Crate: App {
        var body: some Scene {
            Window("Crate", id: "studio") {
                Studio()
                    .frame(minWidth: 850, minHeight: 610)
            }
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentMinSize)
            .defaultSize(width: 1160, height: 780)
        }
    }
#endif

struct Studio: View {
    @StateObject private var model: MixEditor
    @ViewState private var discover = false
    @ViewState private var sidebar = true
    @ViewState private var editingTitle = false
    @ViewState private var beforeRename = ""
    @ViewState private var requestRescan = false
    @ViewState private var showHealth = false
    @ViewState private var nextFolder: URL?
    @ViewState private var confirmSwitch = false
    @FocusState private var focus: Field?
    @Environment(\.accessibilityReduceMotion) private var reduced
    enum Field: Hashable { case title, search, brief }
    let live: Bool

    init(editor: MixEditor? = nil, live: Bool = true) {
        _model = StateObject(wrappedValue: editor ?? MixEditor())
        self.live = live
    }

    var body: some View {
        GeometryReader { proxy in
            let rail: CGFloat = proxy.size.width < 980 ? 219 : 248
            let detailWidth = proxy.size.width - (sidebar ? rail : 0)
            let compact = detailWidth < 720
            let short = proxy.size.height < 680
            HStack(spacing: 0) {
                if sidebar && model.library != nil {
                    LibraryRail(model: model, rescan: askForScan, short: short)
                        .frame(width: rail)
                    Divider()
                }
                VStack(spacing: 0) {
                    if model.library != nil {
                        topBar
                        VStack(alignment: .leading, spacing: short ? 12 : 16) {
                            playlistHeader(compact: compact, short: short)
                            promptBar
                            searchBar(compact: compact)
                        }
                        .padding(.horizontal, compact ? 18 : Ink.inset)
                        .padding(.top, short ? 4 : 10)
                        .padding(.bottom, 10)
                        PlaylistRows(model: model, compact: compact, wide: detailWidth > 940)
                        utilityBar
                    } else {
                        noLibrary
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Ink.paper)
            }
        }
        .background(Ink.sidebar)
        .tint(Ink.accent)
        .disabled(model.busy)
        .overlay { if model.canCancel { ScanProgress(editor: model) } }
        .sheet(isPresented: $showHealth) {
            if let snapshot = model.snapshot { LibraryReport(snapshot: snapshot, connected: model.connected) }
        }
        .sheet(isPresented: Binding(get: { model.importing != nil }, set: { if !$0 { model.dismissImport() } }))
        {
            if let preview = model.importing { ImportPreview(plan: preview, editor: model) }
        }
        .alert("Switch libraries?", isPresented: $confirmSwitch) {
            Button("Cancel", role: .cancel) { nextFolder = nil }
            Button("Switch") {
                if let folder = nextFolder { Task { await model.open(folder) } }
                nextFolder = nil
            }
        } message: {
            Text(
                "This replaces the current mix and saved index after a successful scan. Existing playlists and audio remain untouched."
            )
        }
        .sheet(isPresented: $discover) {
            Explore(
                finder: FinderModel(query: model.picked?.artist ?? ""), suggested: model.artists,
                library: model.library
            ) {
                reference in
                model.draft.reference = reference
                model.feedback = nil
                focus = .brief
            }
        }
        .alert("Check this library again?", isPresented: $requestRescan) {
            Button("Cancel", role: .cancel) {}
            Button("Check changes") { Task { await model.rescan() } }
            Button("Verify all audio") { Task { await model.rescan(force: true) } }
        } message: {
            Text(
                "Check changes reuses unchanged files. Verify all audio decodes every FLAC again. Both keep your music untouched."
            )
        }
        .onChange(of: focus) { if focus != .title { editingTitle = false } }
        .task {
            guard live else { return }
            await model.load()
            while !Task.isCancelled {
                await model.checkConnection()
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
            }
        }
    }

    private func askForScan() { requestRescan = true }
    private func chooseFolder() {
        guard
            let url = FolderPicker.choose("Open a player or a folder containing Music", action: "Open Library")
        else { return }
        if model.library != nil && !model.isDemo {
            nextFolder = url
            confirmSwitch = true
        } else {
            Task { await model.open(url) }
        }
    }
    private func pickImport() {
        guard let url = FolderPicker.choose("Choose a folder of finished FLAC files", action: "Preview") else {
            return
        }
        Task { await model.previewImport(url) }
    }
    private func rename() {
        beforeRename = model.name
        editingTitle = true
        focus = .title
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button(sidebar ? "Hide sidebar" : "Show sidebar", systemImage: "sidebar.left") {
                sidebar.toggle()
            }
            .buttonStyle(.plain).labelStyle(.iconOnly).font(.system(size: 16))
            .keyboardShortcut("s", modifiers: [.command, .control])
            .help("Show or hide the sidebar")
            if !sidebar {
                Label(model.connected ? model.sourceLabel : "Offline", systemImage: "sdcard")
                    .foregroundStyle(Ink.subtle).font(Ink.detail).lineLimit(1)
            }
            if model.library != nil {
                Menu {
                    Button("Open library…", systemImage: "folder", action: chooseFolder)
                        .keyboardShortcut("o", modifiers: .command)
                    if !model.isDemo {
                        Button("Check for changes…", systemImage: "arrow.clockwise", action: askForScan)
                            .disabled(!model.connected)
                        Button("Review files…", systemImage: "checklist") { showHealth = true }
                        Button("Preview import…", systemImage: "square.and.arrow.down", action: pickImport)
                            .disabled(!model.connected)
                    }
                } label: {
                    Label("Library", systemImage: "externaldrive")
                }.fixedSize()
                Menu {
                    Button("Unique Songs", systemImage: "square.stack") { model.selectUnique() }
                    Divider()
                    ForEach(MixPreset.allCases, id: \.self) { preset in
                        Button(preset.rawValue) { model.choosePreset(preset) }
                    }
                } label: {
                    Label("Quick mixes", systemImage: "waveform")
                }.fixedSize().disabled(model.pending)
            }
            Spacer()
            if let record = model.snapshot {
                let issues = record.skipped.count + record.tracks.filter { !$0.missing.isEmpty }.count
                Button(
                    issues == 0 ? "Report" : "Review \(issues)",
                    systemImage: issues == 0 ? "checkmark.circle" : "checklist"
                ) {
                    showHealth = true
                }.buttonStyle(.borderless).help("Review missing artwork, metadata and skipped files")
            }
            Button("Discover", systemImage: "safari") { discover = true }
                .keyboardShortcut("d", modifiers: .command)
                .buttonStyle(.borderless)
                .foregroundStyle(Ink.accent).font(.body.weight(.medium))
            if model.previous != nil && !model.pending {
                Button("Undo mix change", systemImage: "arrow.uturn.backward") { model.undo() }
                    .keyboardShortcut("z", modifiers: [.command, .option])
                    .buttonStyle(.plain).labelStyle(.iconOnly)
                    .help("Undo the last playlist change")
            }
        }
        .frame(height: 38)
        .padding(.leading, sidebar ? Ink.inset : 88)
        .padding(.trailing, Ink.inset)
    }

    private func playlistHeader(compact: Bool, short: Bool) -> some View {
        HStack(spacing: compact ? 16 : 24) {
            Sleeve(images: model.art.sleeve(model.rows), size: short ? 110 : compact ? 124 : 148)
            VStack(alignment: .leading, spacing: short ? 7 : 10) {
                HStack(spacing: 8) {
                    if editingTitle {
                        TextField("Playlist name", text: $model.name)
                            .font(.title.bold()).textFieldStyle(.roundedBorder)
                            .focused($focus, equals: .title)
                            .onAppear { focus = .title }
                            .onSubmit {
                                focus = nil
                                editingTitle = false
                            }
                            .onExitCommand {
                                model.name = beforeRename
                                editingTitle = false
                                focus = nil
                            }
                        Button("Done") {
                            focus = nil
                            editingTitle = false
                        }
                    } else {
                        Button(action: rename) {
                            HStack(spacing: 9) {
                                Text(model.name.isEmpty ? "Name this mix" : model.name)
                                    .font(compact || short ? .system(size: 28, weight: .bold) : Ink.title)
                                    .lineLimit(1).truncationMode(.tail).tracking(-0.6)
                                Image(systemName: "pencil").foregroundStyle(Ink.subtle)
                                    .font(.system(size: 15, weight: .medium))
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Rename playlist, " + model.name)
                        .help("Rename " + model.name)
                        .keyboardShortcut("r", modifiers: .command)
                    }
                }
                if !Storage.validName(model.name) {
                    Label(
                        "Enter a short name without file path symbols.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .foregroundStyle(Ink.warning).font(.callout).lineLimit(2)
                    .help("Use up to 120 UTF-8 bytes. Avoid leading dots and reserved filename characters.")
                } else {
                    Text(model.summary)
                        .foregroundStyle(Ink.subtle).font(.system(size: 14, weight: .medium))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.86)
                }
                Group {
                    if model.pending {
                        HStack(spacing: 12) {
                            Button(
                                model.needsPrompt
                                    ? (model.draft.reference.isEmpty ? "Mix locally" : "Mix from reference")
                                    : "Update mix",
                                systemImage: model.needsPrompt ? "sparkles" : "checkmark"
                            ) {
                                Task { await model.apply() }
                            }
                            .buttonStyle(PrimaryAction())
                            .disabled(model.draft.limit == nil)
                            .keyboardShortcut(.return, modifiers: .command)
                            Button("Revert") { model.revert() }
                                .help("Keep the songs shown and discard new filter settings")
                            if !compact {
                                Text("Preview unchanged").font(Ink.detail).foregroundStyle(Ink.subtle)
                            }
                        }
                    } else {
                        HStack(spacing: 10) {
                            if model.isDemo {
                                Button("Open library…", systemImage: "folder", action: chooseFolder)
                                    .buttonStyle(PrimaryAction())
                                    .help("Choose your music to export a playlist")
                            } else if model.connected {
                                Button("Export to card", systemImage: "sdcard") {
                                    if let source = model.snapshot?.source {
                                        Task { await model.save(to: .card(source)) }
                                    }
                                }
                                .buttonStyle(PrimaryAction())
                                .keyboardShortcut("e", modifiers: .command)
                                .disabled(!model.canExport)
                                .help("Export the songs below as an M3U8 to your selected library root")
                                saveLocally
                            } else {
                                saveLocally.buttonStyle(PrimaryAction())
                            }
                            if model.rows.count < 2 {
                                Button("New selection") { model.generate() }
                            } else {
                                Menu {
                                    Button("Shuffle order") { model.shuffle() }
                                        .keyboardShortcut("s", modifiers: [.command, .shift])
                                    Button("New selection") { model.generate() }
                                } label: {
                                    Label("Shuffle", systemImage: "shuffle")
                                } primaryAction: {
                                    model.shuffle()
                                }
                                .fixedSize()
                                .help("Shuffle these songs, or use the menu for a new selection")
                            }
                        }
                    }
                }
                .controlSize(compact || short ? .regular : .large)
                .lineLimit(1).padding(.top, short ? 0 : 4)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var saveLocally: some View {
        Button("Save on Mac", systemImage: "square.and.arrow.down") {
            guard
                let folder = FolderPicker.choose(
                    "Choose where to save a portable playlist", action: "Save Here")
            else { return }
            Task { await model.save(to: .copy(folder)) }
        }
        .keyboardShortcut("s", modifiers: .command)
        .disabled(!model.canExport)
        .help("Save a portable M3U8 with paths relative to the player root")
    }

    private var promptBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !model.draft.reference.isEmpty {
                activeRule("Album reference", model.draft.reference, "square.stack") {
                    model.draft.reference = ""
                }
            }
            if let seed = model.draft.seed {
                activeRule("Similar to", seed.title + " by " + seed.artist, "waveform") {
                    model.draft.seed = nil
                }
            }
            HStack(spacing: 10) {
                Image(systemName: "sparkles").foregroundStyle(Ink.accent)
                    .font(.system(size: 16, weight: .medium)).accessibilityHidden(true)
                TextField(
                    "Describe your mix", text: $model.draft.prompt,
                    prompt: Text("Describe a mix, like 12 quiet songs for a rainy night")
                )
                .textFieldStyle(.plain).focused($focus, equals: .brief)
                .accessibilityLabel("Describe a mix on this Mac")
                .onSubmit { if model.pending { Task { await model.apply() } } }
                if !model.draft.prompt.isEmpty {
                    clearButton("Clear mix description") { model.draft.prompt = "" }
                }
                Divider().frame(height: 18)
                Label("On this Mac", systemImage: "desktopcomputer")
                    .font(Ink.detail).foregroundStyle(Ink.subtle)
                    .fixedSize()
                    .help("Your description and songs stay on this Mac")
            }
            .padding(.horizontal, 13)
            .frame(height: 42)
            .background(Ink.soft, in: RoundedRectangle(cornerRadius: Ink.corner))
            .overlay(
                RoundedRectangle(cornerRadius: Ink.corner)
                    .strokeBorder(
                        focus == .brief ? Ink.accent : Ink.rule, lineWidth: focus == .brief ? 2 : 0.5))
        }
    }

    private func activeRule(_ label: String, _ text: String, _ symbol: String, _ clear: @escaping () -> Void)
        -> some View
    {
        HStack(spacing: 6) {
            Label(label, systemImage: symbol).foregroundStyle(Ink.accent)
            Text(text).lineLimit(1).help(text)
            clearButton("Clear " + label.lowercased(), action: clear)
        }.font(Ink.detail)
    }

    private func clearButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(label, systemImage: "xmark.circle.fill", action: action)
            .buttonStyle(.plain).foregroundStyle(Ink.subtle).labelStyle(.iconOnly).help(label)
    }

    private func searchBar(compact: Bool) -> some View {
        HStack(spacing: 12) {
            Text("Songs").font(.system(size: 19, weight: .semibold)).accessibilityAddTraits(.isHeader)
            if model.busy { ProgressView().controlSize(.small) }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Button("Find songs", systemImage: "magnifyingglass") { focus = .search }
                    .buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(Ink.subtle)
                    .keyboardShortcut("f", modifiers: .command)
                    .help("Filter this mix by song, artist or album")
                TextField("Filter songs", text: $model.draft.query, prompt: Text("Song, artist or album"))
                    .textFieldStyle(.plain).focused($focus, equals: .search)
                    .onSubmit { if model.pending { Task { await model.apply() } } }
                    .onExitCommand {
                        model.draft.query = ""
                        focus = nil
                    }
                if !model.draft.query.isEmpty {
                    clearButton("Clear song filter") { model.draft.query = "" }
                }
            }
            .padding(.horizontal, 9)
            .frame(width: compact ? 202 : 244, height: 28)
            .background(Ink.soft, in: RoundedRectangle(cornerRadius: 7))
            .overlay(
                RoundedRectangle(cornerRadius: 7).strokeBorder(
                    focus == .search ? Ink.accent : Ink.rule, lineWidth: focus == .search ? 2 : 0.5))
        }
    }

    private var noLibrary: some View {
        VStack(spacing: 18) {
            Spacer()
            if model.busy {
                if !model.canCancel { ProgressView("Opening library…") }
            } else {
                if let mark = Ink.appIcon {
                    Image(nsImage: mark).resizable().scaledToFit().frame(width: 132, height: 132)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "opticaldisc.fill").font(.system(size: 60)).foregroundStyle(Ink.accent)
                }
                VStack(spacing: 8) {
                    Text("Welcome to Crate").font(.largeTitle.bold()).multilineTextAlignment(.center)
                    Text(
                        "Make playlists for your portable player.\nChoose a card or folder containing Music to scan your FLACs."
                    )
                    .font(.body).foregroundStyle(Ink.subtle).multilineTextAlignment(.center)
                }
                HStack(spacing: 16) {
                    Button("Open library…", systemImage: "folder", action: chooseFolder)
                        .buttonStyle(PrimaryAction()).keyboardShortcut("o", modifiers: .command)
                    Button("Try sample library") { model.openDemo() }.buttonStyle(.borderless)
                }.controlSize(.large)
                if let note = model.feedback {
                    Label(note.text, systemImage: "exclamationmark.circle")
                        .foregroundStyle(Ink.warning).multilineTextAlignment(.center).frame(maxWidth: 450)
                } else {
                    Label("Your library index stays on this Mac.", systemImage: "lock").font(Ink.detail)
                        .foregroundStyle(Ink.subtle)
                }
            }
            Spacer()
        }.frame(maxWidth: .infinity).padding(32)
    }

    private var utilityBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                if let activity = model.activity {
                    ProgressView().controlSize(.small)
                    Text(activity)
                } else if let note = model.feedback {
                    switch note {
                    case .saved(let url):
                        Label(note.text, systemImage: "checkmark.circle.fill").foregroundStyle(Ink.accent)
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                            .buttonStyle(.borderless).foregroundStyle(Ink.accent)
                    case .failure(let reason):
                        Label(reason, systemImage: "exclamationmark.triangle").help(reason).lineLimit(2)
                    case .info(let message): Text(message).foregroundStyle(Ink.subtle)
                    }
                    Spacer(minLength: 4)
                    if model.previous != nil && !model.pending {
                        Button("Undo") { model.undo() }
                    }
                    clearButton("Dismiss message") { model.feedback = nil }
                } else if model.pending {
                    Label(
                        model.draft.limit == nil
                            ? "Enter 1 to 5,000 or choose All."
                            : "Press ⌘ Return to update, or revert before exporting.",
                        systemImage: "slider.horizontal.3")
                } else {
                    if let song = model.picked {
                        Button("More like this", systemImage: "waveform") { model.similar(song) }
                            .keyboardShortcut("m", modifiers: [.command, .shift])
                        Button("Remove from mix", systemImage: "minus.circle") { model.remove(song) }
                            .help("Remove this song from the preview only")
                    }
                    Spacer(minLength: 6)
                    Text(
                        model.isDemo
                            ? "Sample library"
                            : model.connected ? "Portable M3U8" : "Offline · Save a copy on Mac"
                    )
                    .foregroundStyle(Ink.subtle).font(Ink.detail)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 20)
            .animation(reduced ? nil : .easeOut(duration: 0.15), value: model.feedback?.text)
        }
    }
}

private struct LibraryRail: View {
    @ObservedObject var model: MixEditor
    let rescan: () -> Void
    let short: Bool
    @ViewState private var artistFilter = ""
    @ViewState private var hovered: String?

    var available: [String] {
        model.artists.filter { artistFilter.isEmpty || $0.localizedCaseInsensitiveContains(artistFilter) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if let icon = Ink.appIcon {
                    Image(nsImage: icon).resizable().frame(width: 32, height: 32)
                        .accessibilityHidden(true)
                }
                Text("Crate").font(.system(size: 22, weight: .bold))
            }
            .padding(.horizontal, 16)
            .padding(.top, short ? 34 : 38)
            .padding(.bottom, short ? 12 : 18)
            if model.library != nil {
                HStack {
                    Text("Artists").font(.headline)
                    Spacer()
                    if !model.draft.artists.isEmpty {
                        Button("Clear \(model.draft.artists.count)") { model.draft.artists = [] }
                            .buttonStyle(.borderless).foregroundStyle(Ink.accent)
                            .accessibilityLabel("Clear selected artists")
                    }
                }.padding(.horizontal, 18)
                if model.artists.count > 8 {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Ink.subtle)
                        TextField("Find an artist", text: $artistFilter).textFieldStyle(.plain)
                            .onExitCommand { artistFilter = "" }
                        if !artistFilter.isEmpty {
                            Button("Clear artist search", systemImage: "xmark.circle.fill") {
                                artistFilter = ""
                            }
                            .buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(Ink.subtle)
                        }
                    }
                    .padding(.horizontal, 9).frame(height: 28)
                    .background(Ink.soft, in: RoundedRectangle(cornerRadius: 7))
                    .padding(.horizontal, 14).padding(.top, 9)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if artistFilter.isEmpty {
                            artistButton(nil)
                        }
                        ForEach(available, id: \.self) { artist in artistButton(artist) }
                        if !artistFilter.isEmpty && available.isEmpty {
                            Text("No artists found").foregroundStyle(Ink.subtle).padding(8)
                        }
                    }.padding(.horizontal, 10).padding(.vertical, 6)
                }
                .frame(maxHeight: .infinity)
                .padding(.top, 4)
                Divider().padding(.horizontal, 16)
                rules.padding(.horizontal, 17).padding(.vertical, short ? 10 : 16)
            } else {
                Spacer()
            }
            Divider()
            HStack(spacing: 10) {
                Image(
                    systemName: model.isDemo
                        ? "square.stack" : model.connected ? "sdcard.fill" : "externaldrive.badge.xmark"
                )
                .font(.system(size: 19)).foregroundStyle(model.connected ? Ink.accent : Color.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.sourceLabel).font(.headline).lineLimit(1).truncationMode(.middle).help(
                        model.sourceLabel)
                    if let lib = model.library {
                        Text(
                            model.isDemo
                                ? "18 sample tracks"
                                : !model.connected
                                    ? "Offline · \(lib.tracks.count) saved"
                                    : "\(lib.tracks.count) FLAC · \(lib.tracks.filter(\.preferred).count) unique"
                        )
                        .font(Ink.detail).foregroundStyle(Ink.subtle).lineLimit(1).minimumScaleFactor(
                            0.86)
                    } else {
                        Text("FLAC · M3U8").font(Ink.detail).foregroundStyle(Ink.subtle)
                    }
                }
                Spacer(minLength: 0)
                if !model.isDemo {
                    Button("Rescan library", systemImage: "arrow.clockwise", action: rescan)
                        .buttonStyle(.borderless).labelStyle(.iconOnly)
                        .disabled(!model.connected)
                        .accessibilityHint("Update the index from the connected SD card")
                        .help("Check the chosen library for changes")
                }
            }.padding(.horizontal, 16).frame(height: short ? 56 : 68)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Ink.sidebar)
    }

    private func artistButton(_ artist: String?) -> some View {
        let isChosen = artist.map { model.draft.artists.contains($0) } ?? model.draft.artists.isEmpty
        let songs = artist.flatMap { model.artistTracks[$0] } ?? model.library?.tracks ?? []
        let label = artist ?? "All artists"
        return Button {
            if let artist {
                if isChosen { model.draft.artists.remove(artist) } else { model.draft.artists.insert(artist) }
            } else {
                model.draft.artists = []
            }
        } label: {
            HStack(spacing: 9) {
                if artist != nil {
                    Cover(url: songs.first.flatMap { model.art.cover($0) }, edge: 26, corner: 5)
                } else {
                    Image(systemName: "person.2.fill").frame(width: 26, height: 26).foregroundStyle(
                        Ink.accent)
                }
                Text(label).lineLimit(2).truncationMode(.middle)
                    .multilineTextAlignment(.leading).minimumScaleFactor(0.94)
                    .fixedSize(horizontal: false, vertical: true)
                    .font(.body.weight(isChosen ? .semibold : .regular))
                Spacer(minLength: 2)
                if isChosen {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(
                        Ink.accent)
                } else {
                    Text(String(songs.count)).font(.system(size: 11)).monospacedDigit().foregroundStyle(
                        Ink.subtle)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: short ? 32 : 36, alignment: .leading)
            .background(
                isChosen ? Ink.accent.opacity(0.14) : hovered == label ? Ink.soft : Color.clear,
                in: RoundedRectangle(cornerRadius: 7)
            )
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .onHover { inside in
                if inside { hovered = label } else if hovered == label { hovered = nil }
            }
            .accessibilityLabel("\(label), \(songs.count) songs")
            .accessibilityAddTraits(isChosen ? .isSelected : [])
            .help(label)
    }

    private var rules: some View {
        VStack(alignment: .leading, spacing: short ? 9 : 12) {
            HStack {
                Text("Mix settings").font(.headline)
                Spacer()
                Button("Reset") { model.reset() }.buttonStyle(.borderless).foregroundStyle(Ink.accent).help(
                    "Reset filters and create a fresh mix")
            }
            HStack {
                Text("Genre")
                Spacer()
                Picker("Genre", selection: $model.draft.genre) {
                    Text("All genres").tag("")
                    ForEach(model.genres, id: \.self) { Text($0).tag($0) }
                }.labelsHidden().frame(maxWidth: 132)
            }
            HStack(spacing: 7) {
                Text("Songs")
                Spacer()
                Button("All") { model.draft.count = "All" }
                    .buttonStyle(.borderless).foregroundStyle(Ink.accent).help("Include every matching song")
                TextField("Number of songs", text: $model.draft.count)
                    .multilineTextAlignment(.trailing).monospacedDigit()
                    .frame(width: 50)
                    .onSubmit { Task { await model.apply() } }
                Stepper(
                    "Number of songs",
                    value: Binding(
                        get: { min(model.draft.limit ?? 25, 5000) }, set: { model.draft.count = String($0) }),
                    in: 1...5000
                )
                .labelsHidden().accessibilityLabel("Number of songs")
                .accessibilityValue(model.draft.count)
            }
            if model.draft.limit == nil {
                Text("Enter 1 to 5,000 or choose All.").foregroundStyle(Ink.warning).font(Ink.detail)
            }
            HStack {
                Toggle("Energy", isOn: $model.draft.useEnergy).toggleStyle(.checkbox)
                Spacer()
                Text(model.draft.useEnergy ? "\(Int((model.draft.energy*100).rounded()))%" : "Any")
                    .font(Ink.detail).foregroundStyle(Ink.subtle).monospacedDigit()
            }
            if model.draft.useEnergy {
                HStack(spacing: 6) {
                    Image(systemName: "moon").accessibilityHidden(true)
                    Slider(value: $model.draft.energy, in: 0...1)
                        .accessibilityLabel("Energy, calm to intense")
                        .accessibilityValue("\(Int((model.draft.energy*100).rounded())) percent")
                    Image(systemName: "bolt.fill").accessibilityHidden(true)
                }.foregroundStyle(Ink.subtle)
            }
            Toggle("Keep duplicates", isOn: $model.draft.duplicates).toggleStyle(.checkbox)
                .help("Include alternate copies from singles and albums in this mix")
        }
    }
}

private struct PlaylistRows: View {
    @ObservedObject var model: MixEditor
    let compact: Bool
    let wide: Bool
    var gap: CGFloat { compact ? 10 : 16 }
    var thumb: CGFloat { compact ? 34 : Ink.rowArt }
    var body: some View {
        GeometryReader { geo in
            let albumWidth = max(110, geo.size.width * (wide ? 0.245 : 0.28))
            VStack(spacing: 0) {
                HStack(spacing: gap) {
                    Text("#").frame(width: 26, alignment: .trailing)
                    HStack(spacing: 5) {
                        sortLabel(.title)
                        Text("/").foregroundStyle(.tertiary)
                        sortLabel(.artist)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    sortLabel(.album).frame(width: albumWidth, alignment: .leading)
                    if wide { Text("Genre").frame(width: 96, alignment: .leading) }
                    sortLabel(.duration).frame(width: 62, alignment: .trailing)
                    Color.clear.frame(width: 26, height: 1)
                }
                .lineLimit(1).font(Ink.column).foregroundStyle(Ink.subtle)
                .padding(.leading, 26).padding(.trailing, 44).frame(height: 30)
                Divider().padding(.horizontal, 15)
                if model.rows.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "music.note.list").font(.system(size: 30)).foregroundStyle(
                            Ink.subtle)
                        Text("No songs in this mix").font(.title3.bold())
                        Text("Try another artist or clear the filters.").foregroundStyle(Ink.subtle)
                        HStack {
                            Button("Reset filters") { model.reset() }
                            if model.previous != nil && !model.pending { Button("Undo") { model.undo() } }
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(selection: $model.selected) {
                        // Keep the table slots stable during reorders. Selection follows the file tag.
                        ForEach(Array(model.rows.enumerated()), id: \.offset) { idx, song in
                            songRow(song, number: idx + 1, albumWidth: albumWidth)
                                .tag(song.id)
                                .listRowInsets(EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10))
                                .listRowSeparator(.hidden)
                                .contextMenu { commands(song) }
                        }
                    }
                    .listStyle(.inset)
                    .scrollContentBackground(.hidden)
                    .onDeleteCommand { if let song = model.picked { model.remove(song) } }
                    .accessibilityLabel("Playlist in export order")
                }
            }
        }
    }

    private func sortLabel(_ field: SortField) -> some View {
        Button {
            model.sort(by: field)
        } label: {
            HStack(spacing: 2) {
                Text(field.rawValue)
                if model.preview.sort == field {
                    Image(systemName: model.preview.ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
            }
        }.buttonStyle(.plain).disabled(model.pending)
            .help("Sort playlist by " + field.rawValue.lowercased())
            .accessibilityLabel("Sort playlist by " + field.rawValue.lowercased())
    }

    private func songRow(_ song: Track, number: Int, albumWidth: CGFloat) -> some View {
        let detail = model.selected == song.id ? Color.primary : Ink.subtle
        return HStack(spacing: gap) {
            Text(String(number)).font(Ink.detail).monospacedDigit().foregroundStyle(detail)
                .frame(width: 26, alignment: .trailing)
            HStack(spacing: 11) {
                Cover(url: model.art.cover(song), edge: thumb)
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.title).font(Ink.track)
                    Text(song.artist).font(Ink.detail).foregroundStyle(detail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help("\(song.title) by \(song.artist)")
            }
            Text(song.album).foregroundStyle(detail).frame(width: albumWidth, alignment: .leading).help(
                song.album)
            if wide { Text(song.style).foregroundStyle(detail).frame(width: 96, alignment: .leading) }
            Text(song.duration).font(.callout).monospacedDigit().foregroundStyle(detail)
                .frame(width: 62, alignment: .trailing)
            Menu {
                commands(song)
            } label: {
                Image(systemName: "ellipsis").frame(width: 22, height: 23)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(detail)
            .frame(width: 26).accessibilityLabel("Actions for " + song.title)
        }
        .lineLimit(1)
        .frame(height: compact ? 48 : 54)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func commands(_ song: Track) -> some View {
        Button("More like this", systemImage: "waveform") { model.similar(song) }.disabled(model.pending)
        Button("Remove from mix", systemImage: "minus.circle") { model.remove(song) }.disabled(model.pending)
    }
}
