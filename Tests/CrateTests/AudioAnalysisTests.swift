import AVFoundation
import Foundation

private enum AudioTestFailure: Error {
    case assertion(String)
}

private func audioExpect(_ condition: Bool, _ message: String) throws {
    if !condition { throw AudioTestFailure.assertion(message) }
}

private func audioReject(
    _ message: String, matching expected: AudioAnalysisError? = nil,
    _ action: () throws -> Void
) throws {
    do {
        try action()
    } catch {
        if let expected {
            try audioExpect((error as? AudioAnalysisError) == expected, "Unexpected error: \(error)")
        }
        try audioExpect(!error.localizedDescription.isEmpty, "Missing error description")
        return
    }
    throw AudioTestFailure.assertion(message)
}

func silenceFLAC(_ url: URL, bits: Int, count: AVAudioFrameCount = 9000) throws {
    try writeFixture(url, bits: bits, count: count, values: [])
}

private func writeFixture(_ url: URL, bits: Int, count: AVAudioFrameCount, values: [Int32]) throws {
    try audioExpect(values.isEmpty || values.count == Int(count) * 2, "Two samples per test frame")
    let pcmFormat: AVAudioCommonFormat = bits == 16 ? .pcmFormatInt16 : .pcmFormatInt32
    let output = try AVAudioFile(
        forWriting: url,
        settings: [
            AVFormatIDKey: kAudioFormatFLAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitDepthHintKey: bits,
        ], commonFormat: pcmFormat, interleaved: true)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: count) else {
        throw AudioTestFailure.assertion("Cannot allocate silence fixture")
    }
    buffer.frameLength = count
    if bits == 16 {
        buffer.int16ChannelData![0].update(repeating: 0, count: Int(count) * 2)
    } else {
        buffer.int32ChannelData![0].update(repeating: 0, count: Int(count) * 2)
    }
    for (index, value) in values.enumerated() {
        if bits == 16 {
            buffer.int16ChannelData![0][index] = Int16(value >> 16)
        } else {
            buffer.int32ChannelData![0][index] = value
        }
    }
    try output.write(from: buffer)
}

func runAudioAnalysisTests(in root: URL) throws {
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

    // Expected hashes were calculated independently over 9000 stereo frames
    // of zero bytes and the explicitly specified little-endian format header.
    let fixtures: [(Int, String, String)] = [
        (
            16, "31d2bdb5d8690db51ad11822f4c61654",
            "5f278071192b2c328b2942c8e314c100081b786883b77719d231659f5c28570d"
        ),
        (
            24, "1bc2e79802f3c5dae30576ed6921499d",
            "cadb815bddbc4da5d85c3e29e0b14afdef52912638f9a49b3e9e574143baf69a"
        ),
    ]
    for (bits, md5, sha) in fixtures {
        let url = root.appendingPathComponent("silence-\(bits).flac")
        try silenceFLAC(url, bits: bits)
        let header = try FLACReader.read(url)
        try audioExpect(
            header.bitsPerSample == bits && header.sampleCount == 9000 && header.pcmMD5 == md5,
            "Incorrect silent fixture")
        let summary = try AudioAnalysis.inspect(url, expectedFrames: 9000, bits: bits, expectedMD5: md5)
        try audioExpect(summary.frames == 9000, "Incorrect frame count for \(bits)-bit FLAC")
        try audioExpect(summary.features == [0, 0, 0], "Silence should produce zero features")
        try audioExpect(summary.pcmDigest == sha, "Incorrect PCM digest for \(bits)-bit FLAC")

        for expectedHash in [nil, "", String(repeating: "0", count: 32), md5.uppercased()] {
            let duplicate = try AudioAnalysis.inspect(
                url, expectedFrames: 0, bits: bits, expectedMD5: expectedHash)
            try audioExpect(duplicate.pcmDigest == sha, "Optional FLAC checksum handling changed the identity")
        }
        try audioReject("Incorrect expected frame count should fail", matching: .frameCount) {
            _ = try AudioAnalysis.inspect(url, expectedFrames: 8999, bits: bits, expectedMD5: md5)
        }
        try audioReject("Missing expected frame should fail", matching: .frameCount) {
            _ = try AudioAnalysis.inspect(url, expectedFrames: 9001, bits: bits, expectedMD5: nil)
        }
        try audioReject("Incorrect checksum should fail", matching: .checksum) {
            _ = try AudioAnalysis.inspect(url, expectedFrames: 9000, bits: bits, expectedMD5: "abc")
        }
        let truncated = root.appendingPathComponent("truncated-\(bits).flac")
        let data = try Data(contentsOf: url)
        try Data(data.prefix(data.count - 8)).write(to: truncated)
        try audioReject("Truncated FLAC should fail") {
            _ = try AudioAnalysis.inspect(truncated, expectedFrames: 9000, bits: bits, expectedMD5: md5)
        }
    }

    // Numeric samples only. Min/max signed values and minus one exercise
    // sign extension and little-endian interleaving at both bit depths.
    let numeric: [(Int, Int32, String, String)] = [
        (
            16, 32768, "98c35df1b0e5673abb6da2cb96d56420",
            "ac3fe641de5fb63a6086b17e309b271d21aa187c658903af55caf0f627c49c61"
        ),
        (
            24, 8_388_608, "2e50587290172de7324a4a4280433ad3",
            "723435cb1eaddebf128ffc366f0beece5faeb13bbe1040c53d4999e40a5cdb72"
        ),
    ]
    for (bits, fullScale, md5, sha) in numeric {
        let samples: [Int32] = [-fullScale, fullScale - 1, -1, 0].map { $0 << (32 - bits) }
        // Core Audio needs a full FLAC block. The first two frames exercise signed limits,
        // followed by zero bytes. The constants are MD5s of the stereo integers in little-endian order.
        let boundary = root.appendingPathComponent("limits-\(bits).flac")
        let padded = samples + Array(repeating: Int32(0), count: 4608 * 2 - samples.count)
        let blockMD5 = bits == 16 ? "013133186ca8e7dd8adadefe524db995" : "1c732c5e094afcd92e6146676d519e17"
        try writeFixture(boundary, bits: bits, count: 4608, values: padded)
        let metadata = try FLACReader.read(boundary)
        try audioExpect(
            metadata.pcmMD5 == blockMD5 && metadata.bitsPerSample == bits, "Boundary fixture values")
        let decoded = try AudioAnalysis.inspect(
            boundary, expectedFrames: 4608, bits: bits, expectedMD5: blockMD5)
        try audioExpect(decoded.frames == 4608 && decoded.features[0] > 0, "Decode signed boundary samples")
        var analysis = PCMAnalysis(sampleRate: 20, channels: 2, bits: bits)
        try analysis.consume(samples.prefix(2))
        try analysis.consume(samples.suffix(2))
        let result = try analysis.finish(expectedFrames: 2, expectedMD5: md5)
        let peak = 1 - 1 / Double(fullScale)
        let quiet = 1 / Double(fullScale)
        let squares = 1 + peak * peak + quiet * quiet
        let expectedEnergy = sqrt(squares / 4)
        let brightness = sqrt(2 * peak * peak / (4 * squares))
        let loudRMS = sqrt((1 + peak * peak) / 2)
        let quietRMS = quiet / sqrt(2)
        let dynamics = (loudRMS - quietRMS) / (2 * loudRMS)
        try audioExpect(result.pcmDigest == sha, "Signed sample digest mismatch")
        try audioExpect(result.features.count == 3, "Expected three features")
        for (actual, expected) in zip(result.features, [expectedEnergy, brightness, dynamics]) {
            try audioExpect(actual.isFinite && abs(actual - expected) < 1e-10, "Feature mismatch")
        }
    }

    let malformed = root.appendingPathComponent("invalid.flac")
    try Data("invalid content".utf8).write(to: malformed)
    try audioReject("Malformed input should fail") {
        _ = try AudioAnalysis.inspect(malformed, expectedFrames: 0, bits: 16, expectedMD5: nil)
    }
    try audioReject("Invalid bit depth should fail", matching: .invalidFormat) {
        _ = try AudioAnalysis.inspect(malformed, expectedFrames: 0, bits: 33, expectedMD5: nil)
    }
    let wav = root.appendingPathComponent("not-flac.wav")
    do {
        let format = AVAudioFormat(
            commonFormat: .pcmFormatInt16, sampleRate: 44_100,
            channels: 1, interleaved: true)!
        let output = try AVAudioFile(
            forWriting: wav, settings: format.settings,
            commonFormat: .pcmFormatInt16, interleaved: true)
        let buffer = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: 128)!
        buffer.frameLength = 128
        buffer.int16ChannelData![0].update(repeating: 0, count: 128)
        try output.write(from: buffer)
    }
    try audioReject("Non-FLAC data format should fail", matching: .invalidFormat) {
        _ = try AudioAnalysis.inspect(wav, expectedFrames: 128, bits: 16, expectedMD5: nil)
    }

    let cancelled = DispatchSemaphore(value: 0)
    let task = Task.detached {
        withUnsafeCurrentTask { $0?.cancel() }
        do {
            _ = try AudioAnalysis.inspect(malformed, expectedFrames: 0, bits: 16, expectedMD5: nil)
        } catch is CancellationError {
            cancelled.signal()
        } catch {}
    }
    try audioExpect(cancelled.wait(timeout: .now() + 5) == .success, "Cancellation should terminate inspection")
    task.cancel()

    var partial = PCMAnalysis(sampleRate: 20, channels: 2, bits: 16)
    try audioReject("Incomplete sample frame should fail", matching: .invalidPCM) {
        try partial.consume([Int32(0)][...])
    }
    var invalid = PCMAnalysis(sampleRate: 20, channels: 1, bits: 16)
    try audioReject("Low-bit data outside declared precision should fail", matching: .invalidPCM) {
        try invalid.consume([Int32(1)][...])
    }
    try audioReject("No decoded frames should fail", matching: .frameCount) {
        _ = try invalid.finish(expectedFrames: 0, expectedMD5: nil)
    }
}
