import Foundation
import ImageIO

enum FLACRepair {
    private static let tagNames: Set<String> = [
        "title", "album", "artist", "albumartist", "genre", "date", "tracknumber", "discnumber",
    ]
    static let maxFileBytes = 256 * 1024 * 1024
    private static let maxMetadataBytes = 64 * 1024 * 1024
    private static let maxBlockBytes = 0xff_ffff
    private static let maxBlocks = 4096
    private static let maxComments = 65_536
    private static let maxArtworkPixels = 64_000_000

    static func addingMissing(to original: Data, tags: [String: String], cover: Data?) throws -> Data {
        guard original.count < maxFileBytes else { throw RepairError.sizeLimit }
        let proposedTags = try normalized(tags)
        let metadata = try parseMetadata(original)
        let missing = proposedTags.filter { metadata.comments?.nonblankTags.contains($0.key) != true }
        let entries = try commentEntries(missing)
        let newComments =
            entries.isEmpty
            ? nil
            : try updatedComments(
                original, current: metadata.comments, entries: entries, addedCount: missing.count
            )
        let picture: Data?
        if let cover, !metadata.hasPicture {
            picture = try pictureBlock(cover)
        } else {
            picture = nil
        }
        guard newComments != nil || picture != nil else { throw RepairError.noChanges }

        let addCommentBlock = newComments != nil && metadata.comments == nil
        let addedBlockCount = (addCommentBlock ? 1 : 0) + (picture == nil ? 0 : 1)
        let existingCommentBytes = metadata.comments?.payload.count ?? 0
        let commentDelta = newComments.map { $0.count - existingCommentBytes } ?? 0
        let growth = commentDelta + (picture?.count ?? 0) + addedBlockCount * 4
        let originalMetadataBytes = metadata.audioStart - original.startIndex - 4
        guard metadata.blocks.count + addedBlockCount <= maxBlocks,
            originalMetadataBytes + growth <= maxMetadataBytes,
            original.count + growth < maxFileBytes
        else { throw RepairError.sizeLimit }

        var result = Data()
        result.reserveCapacity(original.count + growth)
        result.append(original.prefix(4))
        for (index, block) in metadata.blocks.enumerated() {
            let isLast = addedBlockCount == 0 && index == metadata.blocks.count - 1
            let payload = block.type == 4 ? newComments ?? original[block.payload] : original[block.payload]
            appendBlock(block.type, payload, last: isLast, to: &result)
        }
        if addCommentBlock, let newComments {
            appendBlock(4, newComments, last: picture == nil, to: &result)
        }
        if let picture {
            appendBlock(6, picture, last: true, to: &result)
        }
        result.append(original[metadata.audioStart...])
        return result
    }

    private struct Block {
        let type: UInt8
        let payload: Range<Int>
    }

    private struct Comments {
        let payload: Range<Int>
        let countOffset: Int
        let count: Int
        let nonblankTags: Set<String>
    }

    private struct Metadata {
        let blocks: [Block]
        let comments: Comments?
        let hasPicture: Bool
        let audioStart: Int
    }

    private static func normalized(_ tags: [String: String]) throws -> [String: String] {
        var result: [String: String] = [:]
        var seen: Set<String> = []
        for (rawKey, rawValue) in tags {
            let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard tagNames.contains(key), seen.insert(key).inserted,
                !value.unicodeScalars.contains(where: { $0.value < 0x20 || (0x7f...0x9f).contains($0.value) })
            else {
                throw RepairError.invalidTag
            }
            if !value.isEmpty { result[key] = value }
        }
        return result
    }

    private static func parseMetadata(_ data: Data) throws -> Metadata {
        guard data.prefix(4) == Data([0x66, 0x4c, 0x61, 0x43]) else {
            throw RepairError.invalidSource
        }
        var blocks: [Block] = []
        var comments: Comments?
        var hasPicture = false
        var offset = data.startIndex + 4
        var last = false
        while !last {
            guard blocks.count < maxBlocks else { throw RepairError.sizeLimit }
            guard data.endIndex - offset >= 4 else { throw RepairError.invalidSource }
            last = data[offset] & 0x80 != 0
            let type = data[offset] & 0x7f
            let length = Int(data[offset + 1]) << 16 | Int(data[offset + 2]) << 8 | Int(data[offset + 3])
            offset += 4
            guard length <= data.endIndex - offset else { throw RepairError.invalidSource }
            let payload = offset..<(offset + length)
            offset = payload.upperBound
            guard offset - data.startIndex - 4 <= maxMetadataBytes else { throw RepairError.sizeLimit }
            guard type != 127, !blocks.isEmpty || type == 0 else { throw RepairError.invalidSource }

            switch type {
            case 0:
                guard blocks.isEmpty, length == 34 else { throw RepairError.invalidSource }
            case 4:
                guard comments == nil else { throw RepairError.invalidSource }
                comments = try parseComments(data, payload: payload)
            case 6:
                try validatePictureStructure(data, payload: payload)
                hasPicture = true
            default:
                break
            }
            blocks.append(Block(type: type, payload: payload))
        }
        guard data.endIndex - offset >= 2, data[offset] == 0xff, data[offset + 1] & 0xfe == 0xf8 else {
            throw RepairError.invalidSource
        }
        return Metadata(blocks: blocks, comments: comments, hasPicture: hasPicture, audioStart: offset)
    }

    private static func parseComments(_ data: Data, payload: Range<Int>) throws -> Comments {
        var cursor = FLACCursor(data[payload], truncated: RepairError.invalidSource)
        try cursor.skip(Int(cursor.uint32(littleEndian: true)))  // Preserve vendor bytes.
        let countOffset = cursor.offset
        let count = Int(try cursor.uint32(littleEndian: true))
        guard count <= maxComments else { throw RepairError.sizeLimit }
        guard count <= cursor.remaining / 4 else { throw RepairError.invalidSource }
        var nonblank: Set<String> = []
        for _ in 0..<count {
            let field = try cursor.take(Int(cursor.uint32(littleEndian: true)))
            guard let separator = field.firstIndex(of: 0x3d), separator > field.startIndex,
                let key = String(data: field[..<separator], encoding: .ascii)?.lowercased(),
                tagNames.contains(key)
            else { continue }
            // A malformed value is still present. Never append a replacement for it.
            let rawValue = String(data: field[(separator + 1)...], encoding: .utf8)
            if rawValue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != true {
                nonblank.insert(key)
            }
        }
        guard cursor.remaining == 0 else { throw RepairError.invalidSource }
        return Comments(payload: payload, countOffset: countOffset, count: count, nonblankTags: nonblank)
    }

    private static func validatePictureStructure(_ data: Data, payload: Range<Int>) throws {
        var cursor = FLACCursor(data[payload], truncated: RepairError.invalidSource)
        try cursor.skip(4)  // Picture type
        try cursor.skip(Int(cursor.uint32()))  // MIME type
        try cursor.skip(Int(cursor.uint32()))  // Description
        try cursor.skip(16)  // Image attributes
        let length = Int(try cursor.uint32())
        guard length == cursor.remaining else { throw RepairError.invalidSource }
    }

    private static func commentEntries(_ tags: [String: String]) throws -> Data {
        var result = Data()
        for (key, value) in tags.sorted(by: { $0.key < $1.key }) {
            let keyLength = key.utf8.count + 1
            guard value.utf8.count <= maxBlockBytes - 4 - keyLength else {
                throw RepairError.sizeLimit
            }
            let length = keyLength + value.utf8.count
            guard result.count <= maxBlockBytes - 4 - length else { throw RepairError.sizeLimit }
            result.append(bytes32(UInt32(length), littleEndian: true))
            result.append(contentsOf: key.uppercased().utf8)
            result.append(0x3d)
            result.append(contentsOf: value.utf8)
        }
        return result
    }

    private static func updatedComments(
        _ data: Data, current: Comments?, entries: Data, addedCount: Int
    ) throws -> Data {
        var result = Data()
        if let current {
            guard current.count + addedCount <= maxComments,
                entries.count <= maxBlockBytes - current.payload.count
            else { throw RepairError.sizeLimit }
            result.append(data[current.payload.lowerBound..<current.countOffset])
            result.append(bytes32(UInt32(current.count + addedCount), littleEndian: true))
            result.append(data[(current.countOffset + 4)..<current.payload.upperBound])
        } else {
            let vendor = Data("Crate".utf8)
            guard entries.count <= maxBlockBytes - 8 - vendor.count else { throw RepairError.sizeLimit }
            result.append(bytes32(UInt32(vendor.count), littleEndian: true))
            result.append(vendor)
            result.append(bytes32(UInt32(addedCount), littleEndian: true))
        }
        result.append(entries)
        return result
    }

    private static func pictureBlock(_ imageData: Data) throws -> Data {
        guard !imageData.isEmpty else { throw RepairError.invalidCover }
        guard imageData.count <= maxBlockBytes - 32 else { throw RepairError.sizeLimit }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(imageData as CFData, options),
            CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
            let type = CGImageSourceGetType(source),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int,
            width > 0, height > 0, width <= maxArtworkPixels / height
        else {
            throw RepairError.invalidCover
        }
        let mime: Data
        switch type as String {
        case "public.png": mime = Data("image/png".utf8)
        case "public.jpeg": mime = Data("image/jpeg".utf8)
        default: throw RepairError.invalidCover
        }
        guard imageData.count <= maxBlockBytes - 32 - mime.count else { throw RepairError.sizeLimit }
        let decodeOptions = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, decodeOptions) else {
            throw RepairError.invalidCover
        }

        var result = bytes32(3)  // Front cover
        result.append(bytes32(UInt32(mime.count)))
        result.append(mime)
        result.append(bytes32(0))  // Empty description
        result.append(bytes32(UInt32(width)))
        result.append(bytes32(UInt32(height)))
        let sampleDepth = properties[kCGImagePropertyDepth] as? Int ?? image.bitsPerComponent
        let hasAlpha = properties[kCGImagePropertyHasAlpha] as? Bool == true
        let components = image.colorSpace?.numberOfComponents ?? 1
        guard (1...64).contains(sampleDepth), (1...16).contains(components) else {
            throw RepairError.invalidCover
        }
        let colorDepth = sampleDepth * (components + (hasAlpha ? 1 : 0))
        result.append(bytes32(UInt32(colorDepth)))
        result.append(bytes32(0))  // Indexed color count unspecified
        result.append(bytes32(UInt32(imageData.count)))
        result.append(imageData)
        return result
    }

    private static func appendBlock(_ type: UInt8, _ payload: Data, last: Bool, to data: inout Data) {
        data.append(type | (last ? 0x80 : 0))
        data.append(UInt8(truncatingIfNeeded: payload.count >> 16))
        data.append(UInt8(truncatingIfNeeded: payload.count >> 8))
        data.append(UInt8(truncatingIfNeeded: payload.count))
        data.append(payload)
    }

    private static func bytes32(_ value: UInt32, littleEndian: Bool = false) -> Data {
        let bigEndian = (0..<4).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
        return Data(littleEndian ? Array(bigEndian.reversed()) : bigEndian)
    }

    private enum RepairError: LocalizedError {
        case invalidSource
        case invalidTag
        case invalidCover
        case sizeLimit
        case noChanges

        var errorDescription: String? {
            switch self {
            case .invalidSource: return "The source FLAC metadata is invalid."
            case .invalidTag: return "A proposed FLAC tag is invalid."
            case .invalidCover: return "The cover is not a valid PNG or JPEG image."
            case .sizeLimit: return "The repaired FLAC exceeds metadata or file size limits."
            case .noChanges: return "No missing FLAC metadata can be added."
            }
        }
    }
}
