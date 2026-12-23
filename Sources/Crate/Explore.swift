import Combine
import SwiftUI

@MainActor
final class FinderModel: ObservableObject {
    enum Mode: Equatable {
        case initial, looking, suggesting, related, albums
        case problem(String)
    }
    @Published var query: String {
        didSet {
            if oldValue != query {
                invalidate()
            }
        }
    }
    @Published private(set) var mode: Mode = .initial
    @Published private(set) var recommendations: [String] = []
    @Published private(set) var results: [Record] = []
    @Published var selected: Int?
    private var request = UUID()
    private var task: Task<Void, Never>?
    var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var busy: Bool { mode == .looking || mode == .suggesting }
    var picked: Record? { results.first { $0.id == selected } }
    init(query: String) { self.query = query }

    func invalidate() {
        task?.cancel()
        request = UUID()
        recommendations = []
        selected = nil
        results = []
        mode = .initial
    }

    func submit(
        related: Bool,
        albums: @escaping (String) async throws -> [Record] = { try await Discovery.shared.albums($0) },
        suggest: @escaping (String) async throws -> [String] = { try await Discovery.related($0) }
    ) {
        guard !term.isEmpty && !busy else { return }
        invalidate()
        mode = related ? .suggesting : .looking
        let token = request
        let text = term
        task = Task { [weak self] in
            do {
                if related {
                    let names = try await suggest(text)
                    guard let self, request == token, !Task.isCancelled else { return }
                    recommendations = names
                    mode = .related
                } else {
                    let records = try await albums(text)
                    guard let self, request == token, !Task.isCancelled else { return }
                    results = records
                    selected = records.first?.id
                    mode = .albums
                }
            } catch {
                guard let self, request == token, !Task.isCancelled else { return }
                mode = .problem(error.localizedDescription)
            }
        }
    }
}

struct Explore: View {
    @StateObject private var finder: FinderModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searching: Bool
    let suggested: [String]
    let library: Library?
    let owned: Set<[String]>
    @ViewState private var country = "TH"
    @ViewState private var missingOnly = false
    private var visible: [Record] {
        return finder.results.filter { !missingOnly || !owned.contains($0.lookup) }
    }
    let onUse: (String) -> Void

    init(finder: FinderModel, suggested: [String], library: Library? = nil, onUse: @escaping (String) -> Void) {
        _finder = StateObject(wrappedValue: finder)
        self.library = library
        self.owned = library?.releases ?? []
        self.suggested = suggested
        self.onUse = onUse
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Discover").font(.title.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 10) {
                TextField("Artist", text: $finder.query)
                    .textFieldStyle(.roundedBorder).focused($searching)
                Button("Similar artists", systemImage: "person.2") {
                    finder.submit(
                        related: true,
                        suggest: { query in
                            let matches = await Task.detached { library?.relatedArtists(to: query) ?? [] }.value
                            if !matches.isEmpty { return matches }
                            return try await Discovery.related(query)
                        })
                }
                .disabled(finder.term.isEmpty || finder.busy)
                Picker("Storefront", selection: $country) {
                    ForEach(["TH", "JP", "US", "GB", "DE", "FR", "AU", "CA", "SG", "TW", "KR"], id: \.self) {
                        Text($0).tag($0)
                    }
                }.labelsHidden().frame(width: 75)
                    .onChange(of: country) { finder.invalidate() }
                Button("Search Apple", systemImage: "magnifyingglass") {
                    let region = country
                    finder.submit(
                        related: false, albums: { try await Discovery.shared.albums($0, country: region) })
                }
                .buttonStyle(PrimaryAction())
                .disabled(finder.term.isEmpty || finder.busy)
            }
            .controlSize(.large)
            .lineLimit(1)
            .onAppear { searching = true }
            Text(
                "Only Search Apple sends the artist and region. Similar artists uses your library or on-device AI."
            )
            .foregroundStyle(Ink.subtle).font(Ink.detail)
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if let record = finder.picked, visible.contains(where: { $0.id == record.id }) {
                Divider()
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(record.collectionName).font(.headline).lineLimit(1)
                        Text(record.artistName).font(Ink.detail).foregroundStyle(Ink.subtle).lineLimit(1)
                    }.help(record.reference)
                    Spacer()
                    Link(
                        "Find CD",
                        destination: Discovery.shop(record.artistName + " " + record.collectionName, cd: true)
                    )
                    Link(
                        "Find lossless",
                        destination: Discovery.shop(
                            record.artistName + " " + record.collectionName, cd: false))
                    Button("Use as reference") {
                        onUse(record.reference)
                        dismiss()
                    }
                    .keyboardShortcut(.return, modifiers: .command)
                }.lineLimit(1)
            }
        }.padding(24).frame(width: 775, height: 530)
            .background(Ink.paper).tint(Ink.accent)
            .onDisappear { finder.invalidate() }
    }

    @ViewBuilder private var content: some View {
        switch finder.mode {
        case .initial:
            names("From your library", suggested)
        case .suggesting, .looking:
            VStack(spacing: 18) {
                ProgressView(finder.mode == .looking ? "Searching Apple…" : "Finding similar artists…")
                Button("Cancel") { finder.invalidate() }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        case .related:
            if finder.recommendations.isEmpty {
                message("No suggestions", "Try a different artist.")
            } else {
                names(
                    "Local suggestions for " + finder.term + " · check the catalogue to verify",
                    finder.recommendations)
            }
        case .albums:
            Toggle("Only albums without a matching artist and title in this library", isOn: $missingOnly)
                .onChange(of: missingOnly) { finder.selected = visible.first?.id }
            if visible.isEmpty {
                message("No albums found", "Check the spelling of \(finder.term) or try another artist.")
            } else {
                List(visible, selection: $finder.selected) { item in
                    HStack(spacing: 12) {
                        AsyncImage(url: item.cover) { state in
                            if let image = state.image {
                                image.resizable().scaledToFill()
                            } else {
                                Cover(url: nil, edge: 50)
                            }
                        }.frame(width: 50, height: 50).clipShape(RoundedRectangle(cornerRadius: 6))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.collectionName).font(Ink.track).lineLimit(1)
                            Text(item.artistName).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Text(item.primaryGenreName ?? "").lineLimit(1).font(.callout).foregroundStyle(
                            .secondary)
                    }.padding(.vertical, 4).help(item.reference).tag(item.id)
                }.listStyle(.inset).scrollContentBackground(.hidden)
                    .accessibilityLabel("Album results for " + finder.term)
            }
        case .problem(let reason):
            message("Couldn’t load results", reason)
        }
    }

    private func names(_ heading: String, _ names: [String]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(heading).font(.headline).lineLimit(1).help(heading)
            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 5
                ) {
                    ForEach(Array(names.enumerated()), id: \.offset) { _, artist in
                        Button {
                            finder.query = artist
                            searching = true
                        } label: {
                            HStack {
                                Image(systemName: "person.crop.circle").foregroundStyle(Ink.accent)
                                Text(artist).lineLimit(1)
                                Spacer()
                                Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(Ink.subtle)
                            }.padding(8).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Select " + artist)
                    }
                }
            }
        }
    }

    private func message(_ title: String, _ subtitle: String) -> some View {
        ContentUnavailableView(title, systemImage: "magnifyingglass", description: Text(subtitle))
    }
}
