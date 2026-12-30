import Foundation

func song(
    _ title: String, path: String, album: String = "Road", artist: String = "Example", key: String? = nil,
    seconds: Int = 200, depth: Int = 16, rate: Int = 44100, features: [Double] = [0, 0, 0]
) -> Track {
    Track(
        path: "Music/\(path).flac", title: title, artist: artist, album: album, genre: "jpop;Alternative",
        stamp: "fixture",
        seconds: seconds, features: features, preferred: true, pcmKey: key, sampleRate: rate, bitDepth: depth)
}

@MainActor
func untilIdle(_ finder: FinderModel) async throws {
    for _ in 0..<200 {
        if !finder.busy { return }
        try await Task.sleep(for: .milliseconds(5))
    }
    throw CheckFailure("Catalogue fixture timed out")
}

let testAlbum = Record(
    artistName: "Brass Orchard", collectionName: "Sidewalk Radio", collectionId: 1,
    primaryGenreName: "Indie Pop", artworkUrl100: nil, collectionType: "Album")

@MainActor
func testMixes() async throws {
    let rows = [
        song("Switch", path: "Vinyl", depth: 24, rate: 96000),
        song("Switch (Remastered 2025)", path: "Disc", seconds: 201),
        song("Switch", path: "Show", album: "Live in Transit", seconds: 201),
        song("Switch", path: "Acoustic", album: "Acoustic"),
        song("Switch", path: "Remix", album: "Remix"),
        song("Switch", path: "Extended", seconds: 230),
        song("Alternate name", path: "Same", key: "duplicate"),
        song("Another name", path: "Better", key: "duplicate", depth: 24),
        song("Separate", path: "Early"),
        song("Separate", path: "Later", rate: 96000),
        song("Separate", path: "Other", artist: "Elsewhere"),
    ]
    var fallback = song("Reading", path: "compilation", artist: "Various Artists", key: "a")
    fallback.missing = ["artist"]
    let sameName = song("Reading", path: "elsewhere", artist: "Various Artists", key: "b")
    try check(
        RecordingChoice.mark([fallback, sameName]).allSatisfy(\.preferred),
        "No title heuristic with fallback artists")
    let marked = RecordingChoice.mark(rows)
    try check(
        marked.filter { !$0.preferred }.map(\.path) == [
            "Music/Vinyl.flac", "Music/Same.flac", "Music/Early.flac",
        ], "Prefer digital, keep other versions, then depth and rate")
    try check(
        RecordingChoice.mark(Array(rows.reversed())).reversed().elementsEqual(marked),
        "Preference is input-order independent")
    let library = try Library(JSONEncoder().encode(marked))
    try check(
        library.matching(artists: ["Example"], genre: "J-Pop", duplicates: false, query: "switch").count == 5,
        "Combined filters")
    try check(
        library.matching(artists: [], genre: "", duplicates: true, query: "").count == 11, "Keep every copy")
    try check(library.matching(artists: [], genre: "Jazz", duplicates: true, query: "").isEmpty, "No match")
    try check(
        library.mix(
            artists: [], genre: "", duplicates: false, query: "", energy: nil, seed: nil, limit: 2,
            shuffle: false) == Array(marked[1...2]), "Stable selection with limit")
    try check(
        library.mix(
            artists: [], genre: "", duplicates: false, query: "", energy: 0.3, seed: marked[4], limit: 2,
            shuffle: false
        ).first == marked[4], "Seed leads the mix")
    try check(
        library.mix(
            artists: [], genre: "", duplicates: false, query: "", energy: 0.3, seed: nil, limit: 2,
            shuffle: false
        ).last?.artist == "Elsewhere", "Break ties across artists")
    let tied = try Library(
        rows: ["A", "A", "A", "A", "B", "B", "C"].enumerated().map { i, artist in
            song("Track \(i)", path: "Track \(i)", artist: artist)
        })
    func ranked(_ limit: Int, among artists: Set<String> = []) -> [String] {
        tied.mix(
            artists: artists, genre: "", duplicates: true, query: "", energy: 0.5,
            seed: nil, limit: limit, shuffle: false
        ).map(\.title)
    }
    try check(
        ranked(10) == [0, 4, 6, 1, 5, 2, 3].map { "Track \($0)" },
        "Equal scores rotate artists, preserve order within each artist and finish exhausted groups")
    try check(ranked(2, among: ["B"]) == ["Track 4", "Track 5"], "One artist can play consecutively")
    try check(ranked(0).isEmpty && ranked(3, among: ["D"]).isEmpty, "No scored candidates")
    try check(marked[0].duration == "3:20", "Duration string")
    try check(
        library.relatedArtists(to: "example") == ["Elsewhere"] && library.relatedArtists(to: "Unknown").isEmpty,
        "Local suggestions")
    try rejects("No empty index") { _ = try Library(rows: []) }
    try rejects("Duplicate path") { _ = try Library(rows: [rows[0], rows[0]]) }
    let bad = [
        song("Bad", path: "../Escape"), song("", path: "untitled"), song("Bad", path: "duration", seconds: -3),
        song("Bad", path: "features", features: [.nan, 0, 0]),
    ]
    for row in bad { try rejects("Malformed track") { _ = try Library(rows: [row]) } }
    let samples = try SampleLibrary.library()
    try check(
        samples.tracks.count == 18 && samples.releases.contains(testAlbum.lookup), "Sample release identity")
    try check(ArtworkIndex().sleeve(samples.tracks).count == 4, "Four distinct covers")
    try check(
        ArtworkIndex().sleeve(Array(repeating: samples.tracks[0], count: 4)).count == 1,
        "Collapse repeated cover")
    try check(
        Preview(rows: []).duration == "0 sec" && Preview(rows: [rows[0]]).duration == "3 min", "Mix summaries")
    try check(Preview(rows: Array(repeating: rows[0], count: 19)).duration == "1 hr 3 min", "Hour summary")
    for (brief, energy) in [
        ("sleep", 0.1), ("ฝน 8 เพลง", 0.22), ("coding", 0.36), ("morning groove", 0.54), ("ドライブ", 0.65),
        ("Energy Boost", 0.9),
    ] {
        try check(MixPlan.fast(brief, genres: [])?.energy == energy, "Offline mood interpretation")
    }
    try check(
        MixPlan.fast("not calm", genres: []) == nil && MixPlan.fast("other", genres: []) == nil,
        "Avoid misinterpreting negations")
    try check(MixPlan.fast("chill 99999 tracks", genres: [])?.count == 5000, "Cap the mix")
    try check(MixPlan.fast("集中 0曲", genres: [])?.count == 1, "Minimum requested mix")
    let rule = try await MixPlan.interpret("Focus Jazz 12 songs", genres: ["Jazz"])
    try check(rule.count == 12 && rule.genre == "Jazz" && rule.energy == 0.36, "Offline rule mapping")
    var settings = MixSettings()
    settings.prompt = "every evening with Marble Signals"
    settings.merge(rule, available: ["Eve", "Marble Signals"])
    try check(settings.artists == ["Marble Signals"] && settings.limit == 12, "Filter named artists only")
    settings.prompt = "Quiet songs when it rains with Marble Signals."
    settings.merge(rule, available: ["Rain", "Marble Signals"])
    try check(settings.artists == ["Marble Signals"], "An artist substring is not an explicit request")
    let many = try Library(
        rows: (0..<5001).map {
            song("Song \($0)", path: "Fixture \($0)", artist: "Artist \($0)")
        })
    let scored = many.mix(
        artists: [], genre: "", duplicates: true, query: "", energy: 0.5, seed: nil,
        limit: 5001, shuffle: false)
    try check(scored == many.tracks, "Equal scores across 5,001 artists use the original tie order")
    let bulk = MixEditor(library: many)
    bulk.selectUnique()
    try check(
        bulk.rows.count == 5001 && bulk.draft.count == "All", "No silent truncation of larger Unique lists")
    bulk.generate()
    try check(bulk.rows.count == 5001, "Reordering keeps all unique songs")
    settings.seed = rows[0]
    settings.refreshSeed(in: samples)
    settings.merge(MixPlan(energy: nil, count: nil, genre: ""), available: [])
    try check(settings.seed == nil && !settings.useEnergy, "Remove missing reference")
    settings.count = "5001"
    try check(settings.limit == nil, "Reject oversized counts")
    let finder = FinderModel(query: "  Brass Orchard ")
    try check(finder.term == "Brass Orchard", "Artist term")
    finder.submit(related: false, albums: { _ in [testAlbum] })
    try await untilIdle(finder)
    try check(
        finder.mode == .albums && finder.picked?.id == 1
            && finder.picked?.reference == "Brass Orchard · Sidewalk Radio · Indie Pop", "Select first result")
    finder.query = "Marble Signals"
    try check(finder.mode == .initial && finder.results.isEmpty, "Drop stale results")
    finder.submit(related: true, suggest: { _ in ["Example"] })
    try await untilIdle(finder)
    try check(finder.mode == .related && finder.recommendations == ["Example"], "Local suggestions")
    finder.submit(related: false, albums: { _ in throw Issue.problem("Offline") })
    try await untilIdle(finder)
    try check(finder.mode == .problem("Offline"), "Surface lookup failures")
    finder.submit(related: false, albums: { _ in [testAlbum] })
    finder.invalidate()
    await Task.yield()
    try check(finder.mode == .initial && finder.selected == nil, "Cancellation cannot restore stale results")
    let none = try await Discovery.shared.albums("  ")
    try check(none.isEmpty, "Empty query stays offline")
    do {
        _ = try await Discovery.shared.albums("Example", country: "bad")
        throw CheckFailure("Malformed region should fail")
    } catch is Issue {}
    for (path, valid) in [
        ("https://is1-ssl.mzstatic.com/a.png", true), ("http://foo.mzstatic.com/a", false),
        ("https://fake-mzstatic.com/a", false), ("https://foo.mzstatic.com:444/a", false),
    ] {
        let album = Record(
            artistName: "X", collectionName: "Y", collectionId: 1, primaryGenreName: nil, artworkUrl100: path,
            collectionType: nil)
        try check((album.cover != nil) == valid, "Only permitted catalogue image host")
    }
    for cd in [true, false] {
        let search = Discovery.shop("A&B / 夜", cd: cd)
        let query = URLComponents(url: search, resolvingAgainstBaseURL: false)?.queryItems
        try check(
            search.host == "www.google.com" && query?.count == 1
                && query?.first?.value?.contains(cd ? "A&B / 夜 CD" : "A&B / 夜 FLAC") == true,
            "Escaped manual store link")
    }
}
