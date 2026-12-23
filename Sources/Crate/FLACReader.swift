import Foundation
import ImageIO

struct FLACInfo: Sendable {
    let tags: [String: String]
    let sampleRate: Int
    let channels: Int
    let bitsPerSample: Int
    let sampleCount: UInt64
    let pcmMD5: String?
    let cover: Data?
}

enum FLACReader {
    private static let maxMetadataBytes = 64 * 1024 * 1024
    private static let maxMetadataBlocks = 4096
    private static let maxComments = 65_536
    private static let maxArtworkPixels = 64_000_000

    static func read(_ url: URL) throws -> FLACInfo {
        guard url.isFileURL,
            try url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else {
            throw ReadError.invalidFile
        }

        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let fileSize = try file.seekToEnd()
        try file.seek(toOffset: 0)

        guard try readExactly(4, from: file) == Data([0x66, 0x4c, 0x61, 0x43]) else {
            throw ReadError.invalidFile
        }

        var stream: StreamInfo?
        var tags: [String: String] = [:]
        var hasComments = false
        var cover: Cover?
        var metadataBytes = 0
        var blockCount = 0
        var isLastBlock = false

        while !isLastBlock {
            guard blockCount < maxMetadataBlocks else { throw ReadError.metadataLimit }
            let header = try readExactly(4, from: file)
            isLastBlock = header[0] & 0x80 != 0
            let type = header[0] & 0x7f
            let length = Int(header[1]) << 16 | Int(header[2]) << 8 | Int(header[3])
            metadataBytes += 4 + length
            blockCount += 1

            guard metadataBytes <= maxMetadataBytes else { throw ReadError.metadataLimit }
            guard UInt64(4 + metadataBytes) <= fileSize else { throw ReadError.truncated }
            guard type != 127, blockCount != 1 || type == 0 else { throw ReadError.invalidMetadata }

            switch type {
            case 0:
                guard stream == nil, length == 34 else { throw ReadError.invalidMetadata }
                stream = try parseStreamInfo(readExactly(length, from: file))
            case 4:
                guard !hasComments else { throw ReadError.invalidMetadata }
                hasComments = true
                try parseComments(readExactly(length, from: file), into: &tags)
            case 6:
                let picture = try parsePicture(readExactly(length, from: file), existingCover: cover)
                if let picture { cover = picture }
            default:
                try file.seek(toOffset: UInt64(4 + metadataBytes))
            }
        }

        guard let stream else { throw ReadError.invalidMetadata }
        // Frame integrity and PCM verification belong to the audio decoder.
        guard fileSize - UInt64(4 + metadataBytes) >= 2 else { throw ReadError.missingAudio }
        let sync = try readExactly(2, from: file)
        guard sync[0] == 0xff, sync[1] & 0xfe == 0xf8 else { throw ReadError.missingAudio }

        return FLACInfo(
            tags: tags, sampleRate: stream.sampleRate, channels: stream.channels,
            bitsPerSample: stream.bitsPerSample, sampleCount: stream.sampleCount,
            pcmMD5: stream.pcmMD5, cover: cover?.data
        )
    }

    private struct StreamInfo {
        let sampleRate: Int
        let channels: Int
        let bitsPerSample: Int
        let sampleCount: UInt64
        let pcmMD5: String?
    }

    private struct Cover {
        let data: Data
        let isFront: Bool
    }

    private static func parseStreamInfo(_ data: Data) throws -> StreamInfo {
        let minBlockSize = Int(data[0]) << 8 | Int(data[1])
        let maxBlockSize = Int(data[2]) << 8 | Int(data[3])
        let minFrameSize = Int(data[4]) << 16 | Int(data[5]) << 8 | Int(data[6])
        let maxFrameSize = Int(data[7]) << 16 | Int(data[8]) << 8 | Int(data[9])
        let packed = data[10..<18].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        let sampleRate = Int(packed >> 44)
        let channels = Int((packed >> 41) & 0x7) + 1
        let bitsPerSample = Int((packed >> 36) & 0x1f) + 1
        let sampleCount = packed & 0xf_ffff_ffff
        guard minBlockSize >= 16, maxBlockSize >= minBlockSize,
            minFrameSize == 0 || maxFrameSize == 0 || minFrameSize <= maxFrameSize,
            sampleRate > 0, (4...32).contains(bitsPerSample)
        else {
            throw ReadError.invalidMetadata
        }

        let digest = data[18..<34]
        let pcmMD5 =
            digest.allSatisfy { $0 == 0 }
            ? nil
            : digest.map {
                String(format: "%02x", $0)
            }.joined()
        return StreamInfo(
            sampleRate: sampleRate, channels: channels, bitsPerSample: bitsPerSample,
            sampleCount: sampleCount, pcmMD5: pcmMD5
        )
    }

    private static func parseComments(_ data: Data, into tags: inout [String: String]) throws {
        var cursor = FLACCursor(data, truncated: ReadError.truncated)
        try cursor.skip(Int(cursor.uint32(littleEndian: true)))  // Vendor
        let count = Int(try cursor.uint32(littleEndian: true))
        guard count <= maxComments else { throw ReadError.metadataLimit }
        guard count <= cursor.remaining / 4 else { throw ReadError.truncated }

        for _ in 0..<count {
            let comment = try cursor.take(Int(cursor.uint32(littleEndian: true)))
            guard let separator = comment.firstIndex(of: 0x3d), separator > comment.startIndex,
                comment[..<separator].allSatisfy({ (0x20...0x7d).contains($0) }),
                let field = String(data: comment[..<separator], encoding: .ascii),
                let rawValue = String(data: comment[(separator + 1)...], encoding: .utf8)
            else {
                continue
            }
            let key = field.lowercased()
            let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty, tags[key] == nil { tags[key] = value }
        }
        guard cursor.remaining == 0 else { throw ReadError.invalidMetadata }
    }

    private static func parsePicture(_ data: Data, existingCover: Cover?) throws -> Cover? {
        var cursor = FLACCursor(data, truncated: ReadError.truncated)
        let isFront = try cursor.uint32() == 3
        let mimeType = try cursor.take(Int(cursor.uint32()))
        try cursor.skip(Int(cursor.uint32()))  // Description
        try cursor.skip(16)  // Width, height, bits per pixel, indexed colors
        let length = Int(try cursor.uint32())
        guard length == cursor.remaining else { throw ReadError.invalidMetadata }
        guard existingCover == nil || (isFront && existingCover?.isFront == false),
            mimeType != Data([0x2d, 0x2d, 0x3e]), length > 0
        else { return nil }

        let image = try cursor.take(length)
        guard isValidArtwork(image) else { return nil }
        return Cover(data: Data(image), isFront: isFront)
    }

    private static func isValidArtwork(_ data: Data) -> Bool {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
            CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int,
            width > 0, height > 0, width <= maxArtworkPixels / height
        else {
            return false
        }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 128,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) != nil
    }

    private static func readExactly(_ count: Int, from file: FileHandle) throws -> Data {
        var data = Data()
        while data.count < count {
            guard let chunk = try file.read(upToCount: count - data.count), !chunk.isEmpty else {
                throw ReadError.truncated
            }
            data.append(chunk)
        }
        return data
    }

    private enum ReadError: LocalizedError {
        case invalidFile
        case invalidMetadata
        case truncated
        case metadataLimit
        case missingAudio

        var errorDescription: String? {
            switch self {
            case .invalidFile: return "The file is not a native FLAC file."
            case .invalidMetadata: return "The FLAC metadata is invalid."
            case .truncated: return "The FLAC file is truncated."
            case .metadataLimit: return "The FLAC metadata exceeds the reader's size limits."
            case .missingAudio: return "The FLAC file has no audio frames."
            }
        }
    }
}
