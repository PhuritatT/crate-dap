import Foundation
import FoundationModels

struct Record: Decodable, Identifiable, Sendable {
    let artistName, collectionName: String
    let collectionId: Int
    let primaryGenreName: String?
    let artworkUrl100: String?
    let collectionType: String?
    var lookup: [String] { [RecordingChoice.normalize(artistName), RecordingChoice.normalize(collectionName)] }
    var cover: URL? {
        guard let raw = artworkUrl100, let u = URL(string: raw), u.scheme == "https",
            let host = u.host?.lowercased(), host.hasSuffix(".mzstatic.com"),
            u.user == nil, u.password == nil, u.port == nil
        else { return nil }
        return u
    }
    var reference: String {
        [artistName, collectionName, primaryGenreName].compactMap { $0 }.joined(separator: " · ")
    }
    var id: Int { collectionId }
}
struct ResultPage: Decodable { let results: [Record] }
actor Discovery {
    static let shared = Discovery()
    var cache: [String: [Record]] = [:]
    var last = Date.distantPast
    private let client: URLSession
    init(client: URLSession = URLSession(configuration: .ephemeral)) { self.client = client }
    nonisolated static func related(_ artist: String) async throws -> [String] {
        guard SystemLanguageModel.default.availability == .available else {
            throw Issue.problem("Choose an indexed artist for local matches, or enable Apple Intelligence.")
        }
        let prompt =
            "Suggest three real music acts stylistically similar to the named artist. Only artist names separated by |, no explanation. Artist: "
            + String(artist.prefix(70))
        let result = try await LanguageModelSession().respond(
            to: prompt, options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 64))
        let names = result.content.split(separator: "|").map {
            String($0).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let clean = names.filter {
            !$0.isEmpty && $0.count < 65 && !$0.contains("/") && !$0.contains(where: { $0.isNewline })
                && $0.lowercased() != artist.lowercased()
        }
        guard !clean.isEmpty else { throw Issue.problem("Try another artist.") }
        return Array(clean.prefix(3))
    }
    func albums(_ name: String, country: String = "TH") async throws -> [Record] {
        let term = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        guard !term.isEmpty else { return [] }
        guard country.utf8.count == 2 && country.utf8.allSatisfy({ (65...90).contains($0) }) else {
            throw Issue.problem("Choose a valid region.")
        }
        let cacheKey = country + " " + term
        if let records = cache[cacheKey] { return records }
        guard Date().timeIntervalSince(last) > 3 else {
            throw Issue.problem("Please wait three seconds before searching again.")
        }
        last = Date()
        var url = URLComponents(string: "https://itunes.apple.com/search")!
        url.queryItems = ["term": term, "entity": "album", "country": country, "limit": "100"].map {
            URLQueryItem(name: $0.key, value: $0.value)
        }
        var request = URLRequest(url: url.url!, timeoutInterval: 12)
        request.httpShouldHandleCookies = false
        let (stream, response) = try await client.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength < 2_000_000
        else { throw Issue.problem("Catalogue unavailable.") }
        var bytes = Data()
        for try await byte in stream {
            guard bytes.count < 2_000_000 else { throw Issue.problem("Catalogue response too large.") }
            bytes.append(byte)
        }
        let records = try JSONDecoder().decode(ResultPage.self, from: bytes).results
        if cache.count >= 32 { cache.removeAll() }
        cache[cacheKey] = records
        return records
    }
    static func shop(_ term: String, cd: Bool) -> URL {
        var url = URLComponents(string: "https://www.google.com/search")!
        url.queryItems = [
            .init(
                name: "q",
                value: term
                    + (cd
                        ? " CD album CDJapan Discogs"
                        : " FLAC download (site:bandcamp.com OR site:ototoy.jp OR site:qobuz.com)"))
        ]
        return url.url!
    }
}

extension Library {
    var releases: Set<[String]> {
        Set(tracks.map { [RecordingChoice.normalize($0.artist), RecordingChoice.normalize($0.album)] })
    }

    func relatedArtists(to artist: String) -> [String] {
        let groups = Dictionary(grouping: tracks.filter(\.preferred), by: \.artist)
        guard
            let key = groups.keys.first(where: {
                RecordingChoice.normalize($0) == RecordingChoice.normalize(artist)
            }),
            let songs = groups[key]
        else { return [] }
        func mean(_ group: [Track]) -> [Double] {
            var result = [0.0, 0.0, 0.0]
            for track in group {
                guard let features = scores[track.id] else { continue }
                for axis in 0..<3 { result[axis] += features[axis] / Double(group.count) }
            }
            return result
        }
        let center = mean(songs)
        let styles = Set(songs.map(\.style))
        var matches = [(cost: Double, artist: String)]()
        for (name, group) in groups where name != key && name != "Unknown Artist" {
            let other = mean(group)
            var cost = 0.0
            for i in 0..<3 { cost += abs(other[i] - center[i]) / 3 }
            if styles.isDisjoint(with: group.map(\.style)) { cost += 0.2 }
            matches.append((cost, name))
        }
        return matches.sorted { ($0.cost, $0.artist) < ($1.cost, $1.artist) }.prefix(6).map(\.artist)
    }
}
