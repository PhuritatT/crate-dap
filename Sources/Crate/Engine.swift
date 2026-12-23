import Foundation
import FoundationModels

struct Track: Codable, Identifiable, Hashable, Sendable {
    let path, title, artist, album, genre, stamp: String
    let seconds: Int
    let features: [Double]
    var preferred: Bool
    var pcmKey: String? = nil
    var missing: [String] = []
    var sampleRate = 0
    var bitDepth = 0
    var integrityMD5 = false
    var artworkKey: String? = nil
    var id: String { path }
    var style: String {
        let first = String(genre.split(separator: ";").first ?? "Unknown")
        return ["jpop", "j-pop"].contains(first.lowercased()) ? "J-Pop" : first
    }
    var duration: String { String(format: "%d:%02d", seconds / 60, seconds % 60) }
    var safe: Bool {
        path.hasPrefix("Music/") && SafePaths.components(path) != nil && path.lowercased().hasSuffix(".flac")
            && seconds >= 0 && seconds < 604800 && features.count == 3 && features.allSatisfy(\.isFinite)
            && (artworkKey.map { $0.utf8.count == 64 && $0.allSatisfy(\.isHexDigit) } ?? true) && !title.isEmpty
            && !artist.isEmpty
    }
}

enum Issue: Error, LocalizedError {
    case problem(String)
    var errorDescription: String? {
        switch self {
        case .problem(let s): return s
        }
    }
}
struct Library: Sendable {
    let tracks: [Track]
    let scores: [String: [Double]]
    init(_ data: Data) throws { try self.init(rows: JSONDecoder().decode([Track].self, from: data)) }
    init(rows: [Track]) throws {
        guard !rows.isEmpty, rows.allSatisfy(\.safe), Set(rows.map(\.path)).count == rows.count else {
            throw Issue.problem("Invalid index. Choose your music folder and rescan.")
        }
        tracks = rows
        let axes = (0..<3).map { i in rows.map { $0.features[i] }.sorted() }
        scores = Dictionary(
            uniqueKeysWithValues: rows.map { song in
                (
                    song.id,
                    (0..<3).map { i in
                        Double(axes[i].partitionIndex(song.features[i])) / Double(rows.count)
                    }
                )
            })
    }
    func matching(artists: Set<String>, genre: String, duplicates: Bool, query: String) -> [Track] {
        tracks.filter { song in
            (duplicates || song.preferred) && (artists.isEmpty || artists.contains(song.artist))
                && (genre.isEmpty || song.style == genre)
                && (query.isEmpty
                    || [song.artist, song.title, song.album].contains {
                        $0.localizedCaseInsensitiveContains(query)
                    })
        }
    }
    func mix(
        artists: Set<String>, genre: String, duplicates: Bool, query: String, energy: Double?, seed: Track?,
        limit: Int, shuffle: Bool = true
    ) -> [Track] {
        var pool = matching(artists: artists, genre: genre, duplicates: duplicates, query: query)
        if shuffle { pool.shuffle() }
        guard energy != nil || seed != nil else { return Array(pool.prefix(max(0, limit))) }
        let goal = seed.flatMap { scores[$0.id] }
        func distance(_ song: Track) -> Double {
            guard let v = scores[song.id] else { return 10 }
            var cost = 0.0
            if let goal, let seed {
                for i in 0..<3 { cost += abs(v[i] - goal[i]) / 3 }
                if song.style != seed.style { cost += 0.13 }
                if song.id == seed.id { cost -= 1 }
            }
            if let energy { cost += abs(0.62 * v[0] + 0.30 * v[1] + 0.08 * (1 - v[2]) - energy) }
            return cost
        }
        guard !pool.isEmpty, limit > 0 else { return [] }
        let distances = pool.map(distance)
        var groups = Dictionary(grouping: pool.indices, by: { pool[$0].artist }).values.map { indices in
            indices.sorted { (distances[$0], $0) > (distances[$1], $1) }
        }
        var played = Array(repeating: 0, count: groups.count)
        var previous: Int?
        func priority(_ artist: Int) -> (Double, Int) {
            guard let offset = groups[artist].last else { return (.infinity, .max) }
            let score = distances[offset] + Double(played[artist]) * 0.014 + (artist == previous ? 0.16 : 0)
            return (score, offset)
        }

        // Leaves hold artist indices. Each parent remembers the better of its two children.
        // Only the selected artist and the previous artist change priority after a pick.
        let leaf = groups.count
        var winners = Array(repeating: 0, count: leaf) + Array(groups.indices)
        func compareChildren(at node: Int) {
            let left = winners[node * 2]
            let right = winners[node * 2 + 1]
            winners[node] = priority(left) < priority(right) ? left : right
        }
        func refresh(_ artist: Int) {
            var node = (leaf + artist) / 2
            while node > 0 {
                compareChildren(at: node)
                node /= 2
            }
        }
        for node in (1..<leaf).reversed() { compareChildren(at: node) }

        var result = [Track]()
        for _ in 0..<min(limit, pool.count) {
            let artist = winners[1]
            guard let offset = groups[artist].popLast() else { break }
            result.append(pool[offset])
            played[artist] += 1
            let last = previous
            previous = artist
            if let last, last != artist { refresh(last) }
            refresh(artist)
        }
        return result
    }
}
extension Array where Element == Double {
    func partitionIndex(_ value: Double) -> Int {
        var l = 0
        var r = count
        while l < r {
            let m = (l + r) / 2
            if self[m] < value { l = m + 1 } else { r = m }
        }
        return l
    }
}

struct MixPlan: Sendable {
    let energy: Double?
    let count: Int?
    let genre: String
    static func fast(_ brief: String, genres: [String]) -> MixPlan? {
        let q = brief.lowercased()
        let moods: [([String], Double)] = [
            (["sleep", "bedtime", "ก่อนนอน", "กล่อม", "おやすみ"], 0.10),
            (["quiet", "rain", "calm", "chill", "ฝน", "สบาย", "เบา ๆ", "ผ่อนคลาย", "チル", "静か"], 0.22),
            (["focus", "study", "coding", "โค้ด", "สมาธิ", "อ่านหนังสือ", "集中"], 0.36),
            (["morning groove", "groove", "ตอนเช้า", "ยามเช้า", "朝の"], 0.54),
            (["driving", "road trip", "ขับรถ", "ドライブ"], 0.65),
            (
                [
                    "workout", "running", "energetic", "energy boost", "boost", "วิ่ง", "ปลุกพลัง", "元気", "ออกกำลัง",
                    "คึกคัก",
                ], 0.9
            ),
        ]
        guard !["not ", "no ", "ไม่"].contains(where: q.contains),
            let value = moods.first(where: { $0.0.contains(where: q.contains) })?.1
        else { return nil }
        let n = q.firstMatch(of: /([0-9]{1,8})\s*(?:songs?|tracks?|เพลง|曲)/).flatMap { Int($0.1) }
        let g = genres.first { q.contains($0.lowercased()) } ?? ""
        return MixPlan(energy: value, count: n.map { min(5000, max(1, $0)) }, genre: g)
    }
    static func interpret(_ brief: String, genres: [String], modelOnly: Bool = false) async throws -> MixPlan {
        if !modelOnly, let plan = fast(brief, genres: genres) { return plan }
        guard SystemLanguageModel.default.availability == .available else {
            throw Issue.problem("Enable Apple Intelligence, or use the energy control.")
        }
        let spec = DynamicGenerationSchema(
            name: "Playlist",
            properties: [
                .init(
                    name: "energy", description: "From 0 for sleep to 100 for a high energy party",
                    schema: .init(type: Int.self, guides: [.range(0...100)])),
                .init(
                    name: "count", description: "How many tracks are requested, or 0 if unspecified",
                    schema: .init(type: Int.self, guides: [.range(0...5000)])),
                .init(
                    name: "genre", description: "Explicit genre or ANY",
                    schema: .init(name: "Genre", anyOf: ["ANY"] + genres)),
            ])
        let schema = try GenerationSchema(root: spec, dependencies: [])
        let session = LanguageModelSession(
            instructions:
                "Choose playlist settings matching the requested music mood. Use ANY unless a genre is explicit."
        )
        let response = try await session.respond(
            to: String(brief.prefix(450)), schema: schema,
            options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 60))
        let energy = try response.content.value(Int.self, forProperty: "energy")
        let count = try response.content.value(Int.self, forProperty: "count")
        let genre = try response.content.value(String.self, forProperty: "genre")
        return MixPlan(
            energy: Double(energy) / 100, count: count == 0 ? nil : count, genre: genre == "ANY" ? "" : genre)
    }
}
