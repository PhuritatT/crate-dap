import Foundation

func runFLACReaderTests() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
        "crate-flac-tests-\(UUID().uuidString)", isDirectory: true
    )
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("synthetic.flac")

    func read(_ data: Data) throws -> FLACInfo {
        try data.write(to: file)
        return try FLACReader.read(file)
    }

    func rejects(_ data: Data, _ name: String) throws {
        try data.write(to: file)
        do {
            _ = try FLACReader.read(file)
        } catch {
            return
        }
        throw FLACFixtureFailure(message: name + " should be rejected")
    }

    let digest = Data(0..<16)
    let stream = flacStreamInfo(digest: digest)
    let comments = flacComments([
        Data("TiTle=  \n  ".utf8), Data("TITLE= Test track \n".utf8),
        Data("title=second".utf8), Data("ARTIST=Test=Artist".utf8),
        Data("DATE=2026".utf8), Data("COMMENT=  ".utf8), Data("=bad".utf8),
        Data("no separator".utf8), Data([0xff, 0x3d, 0x31]),
        Data([0x58, 0x3d, 0xc3, 0x28]), Data("ALBUM=ตัวอย่าง".utf8),
    ])
    // Synthetic 1x1 PNG images consisting of a single red or green pixel.
    let red = Data(
        base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC")!
    let green = Data(
        base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNg+M8AAAICAQB7CYF4AAAAAElFTkSuQmCC")!
    let fixture = flacFile([
        (0, stream), (1, Data(repeating: 0, count: 8)), (126, Data([0xab])),
        (4, comments), (6, flacPicture(3, Data([1, 2, 3]))),
        (6, flacPicture(4, red)), (6, flacPicture(3, green)),
        (6, flacPicture(3, red)),
    ])
    let result = try read(fixture)
    try flacCheck(result.sampleRate == 48_000, "sample rate")
    try flacCheck(result.channels == 2, "channel count")
    try flacCheck(result.bitsPerSample == 24, "bit depth")
    try flacCheck(result.sampleCount == 987_654_321, "36-bit sample count")
    try flacCheck(result.pcmMD5 == "000102030405060708090a0b0c0d0e0f", "lowercase MD5")
    try flacCheck(
        result.tags == [
            "title": "Test track", "artist": "Test=Artist", "date": "2026", "album": "ตัวอย่าง",
        ], "normalized comments")
    try flacCheck(result.cover == green, "prefer first valid front cover")
    try flacCheck(try Data(contentsOf: file) == fixture, "source bytes remain unchanged")

    let upper = try read(
        flacFile(
            [
                (0, flacStreamInfo(sampleRate: 1_048_575, channels: 8, bits: 32, sampleCount: 0xf_ffff_ffff))
            ], audio: Data([0xff, 0xf9, 0x00])))
    try flacCheck(
        upper.sampleRate == 1_048_575 && upper.channels == 8
            && upper.bitsPerSample == 32 && upper.sampleCount == 0xf_ffff_ffff, "packed upper bounds")
    try flacCheck(upper.pcmMD5 == nil && upper.cover == nil && upper.tags.isEmpty, "empty optional metadata")

    let lower = try read(
        flacFile([
            (0, flacStreamInfo(sampleRate: 1, channels: 1, bits: 4, sampleCount: 0)),
            (4, flacComments([])), (6, flacPicture(3, Data(), mime: "image/png")),
            (6, flacPicture(3, Data("https://invalid.invalid/image.png".utf8), mime: "-->")),
            (6, flacPicture(4, red)), (6, flacPicture(3, Data([0xaa]))),
        ]))
    try flacCheck(
        lower.sampleRate == 1 && lower.channels == 1 && lower.bitsPerSample == 4
            && lower.sampleCount == 0, "packed lower bounds and unknown count")
    try flacCheck(lower.cover == red && lower.tags.isEmpty, "valid non-front fallback")

    try rejects(Data(), "empty source")
    try rejects(Data("not FLAC".utf8), "bad marker")
    try rejects(flacFile([(1, Data()), (0, stream)]), "STREAMINFO must be first")
    try rejects(flacFile([(0, Data(stream.dropLast()))]), "invalid STREAMINFO length")
    try rejects(flacFile([(0, stream), (0, stream)]), "duplicate STREAMINFO")
    try rejects(flacFile([(0, flacStreamInfo(sampleRate: 0))]), "zero sample rate")
    try rejects(flacFile([(0, flacStreamInfo(bits: 3))]), "invalid bit depth")
    var badBlocks = stream
    badBlocks[0] = 0
    badBlocks[1] = 15
    try rejects(flacFile([(0, badBlocks)]), "minimum block size")
    badBlocks = stream
    badBlocks[2] = 0
    badBlocks[3] = 16
    try rejects(flacFile([(0, badBlocks)]), "block size ordering")
    var badFrames = stream
    badFrames[6] = 2
    badFrames[9] = 1
    try rejects(flacFile([(0, badFrames)]), "frame size ordering")
    try rejects(flacFile([(0, stream), (127, Data())]), "invalid metadata block type")
    try rejects(flacFile([(0, stream)], audio: Data()), "metadata-only FLAC")
    try rejects(flacFile([(0, stream)], audio: Data([0xff])), "truncated frame sync")
    try rejects(flacFile([(0, stream)], audio: Data([0xff, 0xfa])), "invalid frame sync")
    try rejects(Data(flacFile([(0, stream)]).prefix(30)), "truncated STREAMINFO")
    try rejects(Data(flacFile([(0, stream), (1, Data())]).dropLast(5)), "truncated metadata header")

    try rejects(flacFile([(0, stream), (4, flacComments([])), (4, flacComments([]))]), "duplicate comments")
    try rejects(flacFile([(0, stream), (4, flacLE32(0xffff_ffff))]), "vendor length beyond block")
    try rejects(flacFile([(0, stream), (4, flacLE32(0) + flacLE32(65_537))]), "comment count limit")
    try rejects(flacFile([(0, stream), (4, flacLE32(0) + flacLE32(1))]), "truncated comment table")
    try rejects(
        flacFile([(0, stream), (4, flacLE32(0) + flacLE32(1) + flacLE32(0xffff_ffff))]),
        "comment length beyond block")
    try rejects(flacFile([(0, stream), (4, flacComments([]) + Data([0]))]), "trailing comment bytes")
    try rejects(flacFile([(0, stream), (6, flacBE32(3))]), "truncated picture header")
    try rejects(flacFile([(0, stream), (6, Data(flacPicture(3, red).dropLast()))]), "truncated picture data")
    try rejects(flacFile([(0, stream), (6, flacPicture(3, red) + Data([0]))]), "trailing picture bytes")
    try rejects(flacFile([(0, stream)] + Array(repeating: (1, Data()), count: 4096)), "metadata block limit")

    // The logical file is larger than the metadata budget. Seek preserves a small physical fixture.
    let sparsePrefix = flacFile([(0, stream)], audio: Data())
    var sparseHeader = sparsePrefix
    sparseHeader[4] = 0
    try sparseHeader.write(to: file)
    let sparseFile = try FileHandle(forWritingTo: file)
    do {
        defer { try? sparseFile.close() }
        try sparseFile.seekToEnd()
        for _ in 0..<5 {
            try sparseFile.write(contentsOf: Data([1, 0xff, 0xff, 0xff]))
            try sparseFile.seek(toOffset: sparseFile.offset() + 0xff_ffff)
        }
        try sparseFile.write(contentsOf: Data([0x81, 0, 0, 0, 0xff, 0xf8]))
    }
    do {
        _ = try FLACReader.read(file)
        throw FLACFixtureFailure(message: "metadata size limit should be enforced")
    } catch let error as FLACFixtureFailure {
        throw error
    } catch {}

    do {
        _ = try FLACReader.read(directory)
        throw FLACFixtureFailure(message: "directory must be rejected")
    } catch let error as FLACFixtureFailure {
        throw error
    } catch {}
}

private struct FLACFixtureFailure: Error {
    let message: String
}

private func flacCheck(_ condition: Bool, _ message: String) throws {
    guard condition else { throw FLACFixtureFailure(message: message) }
}

private func flacBE32(_ value: UInt32) -> Data {
    Data((0..<4).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
}

private func flacLE32(_ value: UInt32) -> Data {
    Data(flacBE32(value).reversed())
}

private func flacStreamInfo(
    sampleRate: UInt64 = 48_000, channels: UInt64 = 2, bits: UInt64 = 24,
    sampleCount: UInt64 = 987_654_321, digest: Data = Data(repeating: 0, count: 16)
) -> Data {
    let packed = sampleRate << 44 | (channels - 1) << 41 | (bits - 1) << 36 | sampleCount
    var data = Data([0x10, 0, 0x10, 0, 0, 0, 0, 0, 0, 0])  // 4096-sample blocks, unknown frame sizes
    data.append(contentsOf: (0..<8).reversed().map { UInt8(truncatingIfNeeded: packed >> ($0 * 8)) })
    data.append(digest)
    return data
}

private func flacFile(_ blocks: [(UInt8, Data)], audio: Data = Data([0xff, 0xf8, 0x00])) -> Data {
    var data = Data([0x66, 0x4c, 0x61, 0x43])
    for (index, block) in blocks.enumerated() {
        let (type, contents) = block
        data.append(type | (index == blocks.count - 1 ? 0x80 : 0))
        data.append(contentsOf: [
            UInt8(truncatingIfNeeded: contents.count >> 16),
            UInt8(truncatingIfNeeded: contents.count >> 8),
            UInt8(truncatingIfNeeded: contents.count),
        ])
        data.append(contents)
    }
    data.append(audio)
    return data
}

private func flacComments(_ entries: [Data]) -> Data {
    let vendor = Data("Crate synthetic fixture".utf8)
    var data = flacLE32(UInt32(vendor.count)) + vendor + flacLE32(UInt32(entries.count))
    for entry in entries {
        data.append(flacLE32(UInt32(entry.count)))
        data.append(entry)
    }
    return data
}

private func flacPicture(_ type: UInt32, _ image: Data, mime: String = "image/png") -> Data {
    let contentType = Data(mime.utf8)
    let description = Data("fixture".utf8)
    var data = flacBE32(type)
    data.append(flacBE32(UInt32(contentType.count)))
    data.append(contentType)
    data.append(flacBE32(UInt32(description.count)))
    data.append(description)
    for field: UInt32 in [1, 1, 24, 0, UInt32(image.count)] {
        data.append(flacBE32(field))
    }
    data.append(image)
    return data
}
