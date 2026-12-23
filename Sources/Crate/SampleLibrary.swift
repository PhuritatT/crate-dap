import Foundation

enum MixPreset: String, CaseIterable {
    case chill = "Morning Chill"
    case groove = "Morning Groove"
    case boost = "Morning Energy Boost"
    case focus = "Deep Focus"
    case steady = "Steady Flow"
    case night = "Night Shift"
    var energy: Double {
        switch self {
        case .chill: return 0.22
        case .groove: return 0.56
        case .boost: return 0.9
        case .focus: return 0.16
        case .steady: return 0.45
        case .night: return 0.32
        }
    }
}

/// Fictional metadata only. No playback, network, export, indexing or card access.
enum SampleLibrary {
    static func library() throws -> Library {
        let releases: [(String, String, String, [String])] = [
            ("Brass Orchard", "Sidewalk Radio", "Indie Pop", ["Borrowed Hours", "Half a Mile", "Tin Roof"]),
            ("なみの窓", "月の台所", "J-Pop", ["青の切符", "深夜の紅茶", "帰りのバス"]),
            ("Marble Signals", "Negative Space", "Electronic", ["House Lights", "Fine Print", "Shortwave"]),
            ("ห้องกระจก", "ก่อนบ่าย", "Thai Pop", ["แสงผ่านม่าน", "วันสีคราม", "รถไฟเที่ยวเช้า"]),
            (
                "Spare Keys Club", "Rooms Above Us", "Jazz",
                ["After the Rainstorm", "Never on Mondays", "First Edition"]
            ),
            ("Pine Orange", "Weather Map", "Instrumental", ["Soft Echo", "High Ceiling", "Dust on the Rail"]),
        ]
        var tracks = [Track]()
        for i in 0..<18 {
            let album = i % releases.count
            let n = i / releases.count
            let (artist, name, genre, titles) = releases[album]
            tracks.append(
                Track(
                    path: "Music/Example/\(i).flac", title: titles[n], artist: artist, album: name,
                    genre: genre,
                    stamp: "demo-\(album)", seconds: 160 + (i * 29) % 130,
                    features: [Double(i * 7 % 19), Double(i * 13 % 17), Double(i * 11 % 13)],
                    preferred: true, sampleRate: 44100, bitDepth: 16))
        }
        return try Library(rows: tracks)
    }
}
