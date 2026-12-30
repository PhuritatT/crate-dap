import Foundation
import ImageIO

func runFLACRepairTests() throws {
    let streamInfo = repairStreamInfo()
    let fakeFrames = Data([0xff, 0xf9, 0x12, 0x34, 0, 0xff, 0xf8, 0xaa])
    let padding = Data(repeating: 0, count: 7)
    let unknown = Data([0xaa, 0x80, 0xbb])
    let png = Data(
        base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC")!

    let vendor = Data("Existing fixture vendor".utf8)
    let entries = [
        Data("TiTle=  ".utf8), Data("TITLE=".utf8), Data("ALBUM=Has album".utf8),
        Data("album= \n".utf8), Data("ARTIST= \n".utf8), Data("CUSTOM=x=y".utf8),
        Data("CUSTOM=another".utf8), Data("no-separator".utf8),
        Data([0x58, 0x3d, 0xff]), Data([0x44, 0x41, 0x54, 0x45, 0x3d, 0xff]),
    ]
    let original = repairFixture(
        [
            (0, streamInfo), (4, repairComments(vendor: vendor, entries: entries)),
            (1, padding), (126, unknown),
        ], frames: fakeFrames)
    let unchanged = original
    let proposed = [
        " Title ": "  New title  ", "ARTIST": " Artist ", "album": "Do not replace",
        "albumartist": " Album artist ", "genre": "ไทย", "date": "2026",
        "tracknumber": "1/2", "discnumber": "1",
    ]
    let result = try FLACRepair.addingMissing(to: original, tags: proposed, cover: png)
    let expectedEntries =
        entries + [
            Data("ALBUMARTIST=Album artist".utf8), Data("ARTIST=Artist".utf8),
            Data("DISCNUMBER=1".utf8), Data("GENRE=ไทย".utf8), Data("TITLE=New title".utf8),
            Data("TRACKNUMBER=1/2".utf8),
        ]
    let expected = repairFixture(
        [
            (0, streamInfo), (4, repairComments(vendor: vendor, entries: expectedEntries)),
            (1, padding), (126, unknown),
            (6, repairPicture(3, image: png, mime: "image/png", depth: 24)),
        ], frames: fakeFrames)
    try repairCheck(result == expected, "append only missing comments and front cover with exact old bytes")
    try repairCheck(original == unchanged, "original remains unchanged")
    let prefixed = Data([0x01, 0x02]) + original
    let slice = prefixed.dropFirst(2)
    let sliced = try FLACRepair.addingMissing(to: slice, tags: proposed, cover: png)
    try repairCheck(sliced == expected, "nonzero Data start index")

    let bare = repairFixture([(0, streamInfo), (1, padding)], frames: fakeFrames)
    let tagOnly = try FLACRepair.addingMissing(to: bare, tags: ["TITLE": "  title  "], cover: nil)
    let expectedNewComments = repairFixture(
        [
            (0, streamInfo), (1, padding),
            (
                4,
                repairComments(
                    vendor: Data("Crate".utf8), entries: [Data("TITLE=title".utf8)]
                )
            ),
        ], frames: fakeFrames)
    try repairCheck(tagOnly == expectedNewComments, "create missing comments block with correct last marker")

    let jpeg = try repairSyntheticImage(png, type: "public.jpeg")
    let jpegOnly = try FLACRepair.addingMissing(to: bare, tags: [:], cover: jpeg)
    let jpegExpected = repairFixture(
        [
            (0, streamInfo), (1, padding), (6, repairPicture(3, image: jpeg, mime: "image/jpeg", depth: 24)),
        ], frames: fakeFrames)
    try repairCheck(jpegOnly == jpegExpected, "preserve JPEG data and write front-picture attributes")

    let existingPicture = repairPicture(4, image: png, mime: "image/png", depth: 24)
    let withPicture = repairFixture([(0, streamInfo), (6, existingPicture)], frames: fakeFrames)
    let picturePreserved = try FLACRepair.addingMissing(to: withPicture, tags: ["genre": "test"], cover: png)
    let expectedPicturePreserved = repairFixture(
        [
            (0, streamInfo), (6, existingPicture),
            (4, repairComments(vendor: Data("Crate".utf8), entries: [Data("GENRE=test".utf8)])),
        ], frames: fakeFrames)
    try repairCheck(picturePreserved == expectedPicturePreserved, "never overwrite existing picture")

    let withComments = repairFixture(
        [
            (0, streamInfo), (4, repairComments(vendor: vendor, entries: [])),
        ], frames: fakeFrames)
    let expandedLast = try FLACRepair.addingMissing(to: withComments, tags: ["tracknumber": "3"], cover: nil)
    try repairCheck(
        expandedLast
            == repairFixture(
                [
                    (0, streamInfo), (4, repairComments(vendor: vendor, entries: [Data("TRACKNUMBER=3".utf8)])),
                ], frames: fakeFrames), "extend last comment block without adding a block")

    func rejects(
        _ source: Data, tags: [String: String] = ["title": "New"], cover: Data? = nil,
        _ expectedMessage: String = "The source FLAC metadata is invalid."
    ) throws {
        do {
            _ = try FLACRepair.addingMissing(to: source, tags: tags, cover: cover)
        } catch {
            try repairCheck(error.localizedDescription == expectedMessage, "expected error: " + expectedMessage)
            return
        }
        throw FLACRepairFixtureFailure(message: "Expected rejection: " + expectedMessage)
    }

    let noChanges = "No missing FLAC metadata can be added."
    let invalidTag = "A proposed FLAC tag is invalid."
    let invalidCover = "The cover is not a valid PNG or JPEG image."
    let sizeLimit = "The repaired FLAC exceeds metadata or file size limits."
    try rejects(result, tags: ["title": "replace", "date": "replace malformed"], cover: png, noChanges)
    try rejects(withPicture, tags: [:], cover: png, noChanges)
    try rejects(bare, tags: ["genre": "  \n "], noChanges)
    try rejects(bare, tags: [:], noChanges)
    try rejects(bare, tags: ["unknown": "custom"], invalidTag)
    try rejects(bare, tags: ["title": "a", "TITLE": "b"], invalidTag)
    try rejects(bare, tags: ["title": "a\u{0000}b"], invalidTag)
    try rejects(bare, tags: [:], cover: Data(), invalidCover)
    try rejects(bare, tags: [:], cover: Data([1, 2, 3]), invalidCover)
    let gif = try repairSyntheticImage(png, type: "com.compuserve.gif")
    try rejects(bare, tags: [:], cover: gif, invalidCover)

    try rejects(Data())
    try rejects(Data("other file".utf8))
    try rejects(repairFixture([(1, padding), (0, streamInfo)], frames: fakeFrames))
    try rejects(repairFixture([(0, Data(streamInfo.dropLast()))], frames: fakeFrames))
    try rejects(repairFixture([(0, streamInfo), (0, streamInfo)], frames: fakeFrames))
    try rejects(repairFixture([(0, streamInfo), (127, Data())], frames: fakeFrames))
    try rejects(Data(repairFixture([(0, streamInfo)], frames: fakeFrames).prefix(7)))
    try rejects(Data(repairFixture([(0, streamInfo)], frames: fakeFrames).prefix(20)))
    try rejects(repairFixture([(0, streamInfo)], frames: Data()))
    try rejects(repairFixture([(0, streamInfo)], frames: Data([0xff, 0xfa])))

    let emptyComments = repairComments(vendor: vendor, entries: [])
    try rejects(repairFixture([(0, streamInfo), (4, emptyComments), (4, emptyComments)], frames: fakeFrames))
    try rejects(repairFixture([(0, streamInfo), (4, repairWordLE(0xffff_ffff))], frames: fakeFrames))
    try rejects(repairFixture([(0, streamInfo), (4, repairWordLE(0) + repairWordLE(1))], frames: fakeFrames))
    try rejects(
        repairFixture(
            [(0, streamInfo), (4, repairWordLE(0) + repairWordLE(1) + repairWordLE(99))], frames: fakeFrames))
    try rejects(repairFixture([(0, streamInfo), (4, emptyComments + Data([1]))], frames: fakeFrames))
    try rejects(
        repairFixture([(0, streamInfo), (4, repairWordLE(0) + repairWordLE(65_537))], frames: fakeFrames),
        sizeLimit)
    let maxComments = repairComments(vendor: vendor, entries: Array(repeating: Data(), count: 65_536))
    try rejects(repairFixture([(0, streamInfo), (4, maxComments)], frames: fakeFrames), sizeLimit)
    try rejects(repairFixture([(0, streamInfo), (6, Data([0, 0, 0, 3]))], frames: fakeFrames))
    try rejects(repairFixture([(0, streamInfo), (6, Data(existingPicture.dropLast()))], frames: fakeFrames))
    try rejects(
        repairFixture(
            [(0, streamInfo)] + Array(repeating: (1, Data()), count: 4096),
            frames: fakeFrames), sizeLimit)
    try rejects(
        repairFixture(
            [(0, streamInfo)] + Array(repeating: (1, Data()), count: 4095),
            frames: fakeFrames), sizeLimit)
}

private struct FLACRepairFixtureFailure: Error {
    let message: String
}

private func repairCheck(_ condition: Bool, _ message: String) throws {
    guard condition else { throw FLACRepairFixtureFailure(message: message) }
}

private func repairWord(_ value: UInt32) -> Data {
    Data((0..<4).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
}

private func repairWordLE(_ value: UInt32) -> Data {
    Data(repairWord(value).reversed())
}

private func repairStreamInfo() -> Data {
    let packed = UInt64(44_100) << 44 | UInt64(1) << 41 | UInt64(15) << 36 | UInt64(4096)
    var result = Data([0x10, 0, 0x10, 0, 0, 0, 0, 0, 0, 0])
    result.append(contentsOf: (0..<8).reversed().map { UInt8(truncatingIfNeeded: packed >> ($0 * 8)) })
    result.append(Data(repeating: 0, count: 16))
    return result
}

private func repairFixture(_ blocks: [(UInt8, Data)], frames: Data) -> Data {
    var result = Data([0x66, 0x4c, 0x61, 0x43])
    for (index, block) in blocks.enumerated() {
        result.append(block.0 | (index == blocks.count - 1 ? 0x80 : 0))
        result.append(contentsOf: [
            UInt8(truncatingIfNeeded: block.1.count >> 16),
            UInt8(truncatingIfNeeded: block.1.count >> 8),
            UInt8(truncatingIfNeeded: block.1.count),
        ])
        result.append(block.1)
    }
    result.append(frames)
    return result
}

private func repairComments(vendor: Data, entries: [Data]) -> Data {
    var result = repairWordLE(UInt32(vendor.count))
    result.append(vendor)
    result.append(repairWordLE(UInt32(entries.count)))
    for entry in entries {
        result.append(repairWordLE(UInt32(entry.count)))
        result.append(entry)
    }
    return result
}

private func repairPicture(_ type: UInt32, image: Data, mime: String, depth: UInt32) -> Data {
    let mimeBytes = Data(mime.utf8)
    var result = repairWord(type)
    result.append(repairWord(UInt32(mimeBytes.count)))
    result.append(mimeBytes)
    for field: UInt32 in [0, 1, 1, depth, 0, UInt32(image.count)] {
        result.append(repairWord(field))
    }
    result.append(image)
    return result
}

private func repairSyntheticImage(_ png: Data, type: String) throws -> Data {
    guard let source = CGImageSourceCreateWithData(png as CFData, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else {
        throw FLACRepairFixtureFailure(message: "invalid synthetic PNG")
    }
    let data = NSMutableData()
    guard let target = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else {
        throw FLACRepairFixtureFailure(message: "cannot create synthetic image")
    }
    CGImageDestinationAddImage(target, image, nil)
    guard CGImageDestinationFinalize(target) else {
        throw FLACRepairFixtureFailure(message: "cannot encode synthetic image")
    }
    return data as Data
}
