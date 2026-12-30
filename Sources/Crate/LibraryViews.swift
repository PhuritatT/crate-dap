import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum FolderPicker {
    static func choose(_ message: String, action: String) -> URL? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = action
        return panel.runModal() == .OK ? panel.url : nil
    }
}

struct ScanProgress: View {
    @ObservedObject var editor: MixEditor
    var body: some View {
        ZStack {
            Rectangle().fill(Ink.paper.opacity(0.91))
            VStack(spacing: 15) {
                Text(editor.activity ?? "Working…").font(.title3.bold())
                if editor.progress > 0 {
                    ProgressView(value: editor.progress).accessibilityLabel("File progress")
                } else {
                    ProgressView().controlSize(.small)
                }
                Button("Cancel", action: editor.cancel).keyboardShortcut(.cancelAction)
            }.frame(width: 340)
        }
    }
}

struct ImportPreview: View {
    let plan: ImportPlan
    @ObservedObject var editor: MixEditor
    @ViewState private var skipped = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Review import").font(.title.bold())
            Text("\(plan.from.lastPathComponent) → \(plan.to.name) / Music").foregroundStyle(.secondary)
                .help("\(plan.from.path) → \(plan.to.music.path)")
            Picker("Files", selection: $skipped) {
                Text("New \(plan.entries.count)").tag(false)
                Text("Skipped \(plan.skipped.count)").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            if skipped {
                NoteList(notes: plan.skipped)
            } else if plan.entries.isEmpty {
                ContentUnavailableView(
                    "No new music", systemImage: "checkmark.circle",
                    description: Text("Review skipped files for details."))
            } else {
                List(plan.entries) { entry in
                    HStack {
                        Text(entry.relative).lineLimit(1).truncationMode(.middle).help(entry.relative)
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: entry.bytes, countStyle: .file))
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                }.listStyle(.inset)
            }
            Text("Only the new files listed here will be copied. Existing music and playlists stay unchanged.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Text(ByteCountFormatter.string(fromByteCount: plan.bytes, countStyle: .file)).font(.headline)
                Spacer()
                Button("Cancel", action: editor.dismissImport).keyboardShortcut(.cancelAction)
                Button("Copy \(plan.entries.count) \(plan.entries.count == 1 ? "file" : "files")") {
                    Task { await editor.applyImport() }
                }
                .buttonStyle(PrimaryAction()).disabled(plan.entries.isEmpty || !editor.connected || editor.busy)
            }
        }.padding(24).frame(width: 670, height: 496).background(Ink.paper).tint(Ink.accent)
            .onAppear { skipped = plan.entries.isEmpty }
    }
}

struct NoteList: View {
    let notes: [ScanNote]
    var body: some View {
        if notes.isEmpty {
            ContentUnavailableView("No skipped files", systemImage: "checkmark.circle")
        } else {
            List(Array(notes.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.path).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle).help(
                        item.path)
                    Text(item.reason).font(.callout).foregroundStyle(.secondary)
                }.padding(.vertical, 4)
            }.listStyle(.inset)
        }
    }
}

struct LibraryReport: View {
    enum Section: String, CaseIterable {
        case tags = "Missing tags & covers"
        case alternate = "Other versions"
        case skipped = "Skipped"
        case all = "All tracks"
    }
    let snapshot: Snapshot
    let connected: Bool
    @Environment(\.dismiss) private var dismiss
    @ViewState private var section: Section
    @ViewState private var selected: Track?

    init(snapshot: Snapshot, connected: Bool) {
        self.snapshot = snapshot
        self.connected = connected
        _section = ViewState(initialValue: Self.startingSection(for: snapshot))
    }

    static func startingSection(for snapshot: Snapshot) -> Section {
        if snapshot.tracks.contains(where: { !$0.missing.isEmpty }) { return .tags }
        if !snapshot.skipped.isEmpty { return .skipped }
        if snapshot.tracks.contains(where: { !$0.preferred }) { return .alternate }
        return .all
    }

    var rows: [Track] {
        switch section {
        case .tags: return snapshot.tracks.filter { !$0.missing.isEmpty }
        case .alternate: return snapshot.tracks.filter { !$0.preferred }
        case .all: return snapshot.tracks
        case .skipped: return []
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Library report").font(.title.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(
                "\(snapshot.tracks.count) decoded · \(snapshot.verifiedCount) with matching FLAC checksum · \(snapshot.skipped.count) skipped"
            )
            .foregroundStyle(.secondary)
            Picker("Report", selection: $section) {
                ForEach(Section.allCases, id: \.self) { choice in Text(choice.rawValue).tag(choice) }
            }.pickerStyle(.segmented).labelsHidden()
            if section == .skipped {
                NoteList(notes: snapshot.skipped)
            } else if rows.isEmpty {
                ContentUnavailableView("Nothing to review", systemImage: "checkmark.seal")
            } else {
                List(rows) { track in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.title).font(.headline).lineLimit(1)
                            Text(track.artist + " · " + track.album).lineLimit(1).foregroundStyle(.secondary)
                            if section == .tags {
                                Text("Missing " + track.missing.joined(separator: ", ")).font(.callout)
                                    .foregroundStyle(Ink.warning)
                            } else {
                                Text(track.path).font(.caption).lineLimit(1).truncationMode(.middle)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if section == .tags {
                            Button("Make copy…") { selected = track }.disabled(!connected)
                        } else {
                            VStack(alignment: .trailing, spacing: 3) {
                                Text("\(track.bitDepth) bit · \(track.sampleRate) Hz")
                                Text(track.integrityMD5 ? "Checksum matched" : "No FLAC checksum").font(
                                    .caption
                                ).foregroundStyle(.secondary)
                            }
                        }
                    }.padding(.vertical, 4).help(track.path)
                }.listStyle(.inset)
            }
            Text(
                section == .alternate
                    ? "Excluded from mixes by default. Matching audio or similar titles and durations can group different masters. Turn on Keep duplicates for all versions."
                    : "Last scan \(snapshot.scannedAt.formatted()). Save corrections to a separate folder on your Mac."
            )
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(24).frame(width: 700, height: 530).background(Ink.paper).tint(Ink.accent)
            .sheet(item: $selected) { CorrectionView(track: $0, source: snapshot.source) }
    }
}

struct CorrectionView: View {
    let track: Track
    let source: LibrarySource
    @Environment(\.dismiss) private var dismiss
    @ViewState private var fields = [String: String]()
    @ViewState private var cover: URL?
    @ViewState private var busy = false
    @ViewState private var feedback: Feedback?

    private func pickImage() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.jpeg, .png]
        picker.message = "Select your original album cover. Its dimensions will be preserved."
        if picker.runModal() == .OK {
            cover = picker.url
            feedback = nil
        }
    }
    private func save() {
        guard !busy,
            let destination = FolderPicker.choose(
                "Choose a separate folder outside this library", action: "Save Copy")
        else { return }
        let input = fields
        let image = cover
        busy = true
        feedback = nil
        Task {
            defer { busy = false }
            do {
                let result = try await Task.detached(priority: .utility) { [track, source] in
                    try MetadataCopy.save(
                        track: track, from: source, fields: input, cover: image, destination: destination)
                }.value
                feedback = .saved(result)
            } catch { feedback = .failure(error.localizedDescription) }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Fill missing details").font(.title2.bold())
            Text(track.path).lineLimit(1).truncationMode(.middle).help(track.path)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                ForEach(track.missing.filter { $0 != "cover" }, id: \.self) { key in
                    GridRow {
                        Text(key == "tracknumber" ? "Track number" : key.capitalized)
                        TextField(
                            "Optional",
                            text: Binding(
                                get: { fields[key] ?? "" },
                                set: {
                                    fields[key] = $0
                                    feedback = nil
                                })
                        ).textFieldStyle(.roundedBorder)
                    }
                }
            }
            if track.missing.contains("cover") {
                Button(
                    cover?.lastPathComponent ?? "Choose JPEG or PNG…", systemImage: "photo", action: pickImage
                ).lineLimit(1)
            }
            if let feedback {
                Text(feedback.text).font(.callout).textSelection(.enabled)
                if case .saved(let url) = feedback {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            } else {
                Text(
                    "The original stays untouched. The new copy is checked for identical audio. The new file must be under 256 MiB."
                )
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save copy…", action: save).buttonStyle(PrimaryAction())
                    .disabled(
                        cover == nil
                            && fields.values.allSatisfy {
                                $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            })
            }
        }.padding(22).frame(width: 510).background(Ink.paper).tint(Ink.accent).disabled(busy)
            .interactiveDismissDisabled(busy)
    }
}
