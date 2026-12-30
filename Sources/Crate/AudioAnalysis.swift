import AudioToolbox
import CryptoKit
import Foundation

struct AudioSummary: Sendable {
    let frames: UInt64
    let features: [Double]
    let pcmDigest: String
}

enum AudioAnalysisError: LocalizedError, Equatable {
    case invalidFormat
    case decoder(OSStatus)
    case frameCount
    case checksum
    case invalidPCM

    var errorDescription: String? {
        switch self {
        case .invalidFormat: return "Unsupported FLAC audio format."
        case .decoder(let status): return "Audio decoding failed (\(status))."
        case .frameCount: return "Decoded frame count does not match FLAC metadata."
        case .checksum: return "Decoded audio does not match the FLAC checksum."
        case .invalidPCM: return "Decoded samples do not match the FLAC bit depth."
        }
    }
}

enum AudioAnalysis {
    static func inspect(
        _ url: URL,
        expectedFrames: UInt64,
        bits: Int,
        expectedMD5: String?
    ) throws -> AudioSummary {
        try Task.checkCancellation()
        guard url.isFileURL, (4...32).contains(bits) else { throw AudioAnalysisError.invalidFormat }

        var reference: ExtAudioFileRef?
        try check(ExtAudioFileOpenURL(url as CFURL, &reference))
        guard let reference else { throw AudioAnalysisError.invalidFormat }
        defer { ExtAudioFileDispose(reference) }

        var source = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: source))
        try check(ExtAudioFileGetProperty(reference, kExtAudioFileProperty_FileDataFormat, &size, &source))
        guard source.mFormatID == kAudioFormatFLAC,
            source.mSampleRate.isFinite,
            (1...1_048_575).contains(source.mSampleRate),
            source.mSampleRate.rounded() == source.mSampleRate,
            (1...8).contains(source.mChannelsPerFrame)
        else {
            throw AudioAnalysisError.invalidFormat
        }

        let channels = Int(source.mChannelsPerFrame)
        var client = AudioStreamBasicDescription(
            mSampleRate: source.mSampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(channels * MemoryLayout<Int32>.size),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(channels * MemoryLayout<Int32>.size),
            mChannelsPerFrame: source.mChannelsPerFrame,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        try check(
            ExtAudioFileSetProperty(
                reference, kExtAudioFileProperty_ClientDataFormat,
                UInt32(MemoryLayout.size(ofValue: client)), &client))

        let capacity = 8192
        var buffer = [Int32](repeating: 0, count: capacity * channels)
        var analysis = PCMAnalysis(sampleRate: Int(source.mSampleRate), channels: channels, bits: bits)
        while true {
            try Task.checkCancellation()
            var count = UInt32(capacity)
            let status = buffer.withUnsafeMutableBytes { bytes in
                var list = AudioBufferList(
                    mNumberBuffers: 1,
                    mBuffers: AudioBuffer(
                        mNumberChannels: source.mChannelsPerFrame,
                        mDataByteSize: UInt32(bytes.count),
                        mData: bytes.baseAddress)
                )
                return ExtAudioFileRead(reference, &count, &list)
            }
            try check(status)
            if count == 0 { break }
            if expectedFrames != 0 && analysis.frames + UInt64(count) > expectedFrames {
                throw AudioAnalysisError.frameCount
            }
            try analysis.consume(buffer.prefix(Int(count) * channels))
        }

        return try analysis.finish(expectedFrames: expectedFrames, expectedMD5: expectedMD5)
    }

    private static func check(_ status: OSStatus) throws {
        if status != noErr { throw AudioAnalysisError.decoder(status) }
    }
}

// Core Audio supplies interleaved, signed, left-aligned 32-bit PCM. Convert
// each sample to FLAC's original signed little-endian representation before
// hashing. The feature accumulator never stores the decoded track.
struct PCMAnalysis {
    private let channels: Int
    private let bits: Int
    private let windowSize: Int
    private var sha = SHA256()
    private var md5 = Insecure.MD5()
    private var totalSquares = 0.0
    private var differenceSquares = 0.0
    private var previous: [Double]
    private var windowSquares = 0.0
    private var windowFrames = 0
    private var windowCount = 0
    private var windowRMS = 0.0
    private var windowRMSSquares = 0.0
    private(set) var frames: UInt64 = 0

    init(sampleRate: Int, channels: Int, bits: Int) {
        self.channels = channels
        self.bits = bits
        windowSize = max(1, sampleRate / 20)
        previous = [Double](repeating: 0, count: channels)
        // Versioned fixed-width format information prevents a byte-identical
        // stream with different audio parameters from being considered equal.
        sha.update(data: Data("crate-pcm-v1\0".utf8))
        for field in [sampleRate, channels, bits] {
            let value = UInt32(field).littleEndian
            sha.update(data: withUnsafeBytes(of: value) { Data($0) })
        }
    }

    mutating func consume(_ samples: ArraySlice<Int32>) throws {
        guard samples.count % channels == 0 else { throw AudioAnalysisError.invalidPCM }
        let bytesPerSample = (bits + 7) / 8
        let shift = 32 - bits
        var bytes = [UInt8](repeating: 0, count: samples.count * bytesPerSample)
        var offset = 0
        var channel = 0

        for aligned in samples {
            let value = aligned >> shift
            guard value << shift == aligned else { throw AudioAnalysisError.invalidPCM }
            let raw = UInt32(bitPattern: value)
            for byte in 0..<bytesPerSample {
                bytes[offset] = UInt8(truncatingIfNeeded: raw >> (byte * 8))
                offset += 1
            }

            let sample = Double(aligned) / 2_147_483_648
            let square = sample * sample
            totalSquares += square
            windowSquares += square
            if frames != 0 {
                let delta = sample - previous[channel]
                differenceSquares += delta * delta
            }
            previous[channel] = sample
            channel += 1

            if channel == channels {
                channel = 0
                frames += 1
                windowFrames += 1
                if windowFrames == windowSize { closeWindow() }
            }
        }
        sha.update(data: bytes)
        md5.update(data: bytes)
    }

    mutating func finish(expectedFrames: UInt64, expectedMD5: String?) throws -> AudioSummary {
        guard frames != 0, expectedFrames == 0 || frames == expectedFrames else {
            throw AudioAnalysisError.frameCount
        }

        if let expectedMD5, !expectedMD5.isEmpty,
            expectedMD5 != String(repeating: "0", count: 32),
            hex(md5.finalize()) != expectedMD5.lowercased()
        {
            throw AudioAnalysisError.checksum
        }
        if windowFrames != 0 { closeWindow() }

        let energy = sqrt(totalSquares / (Double(frames) * Double(channels)))
        let brightness = totalSquares > 0 ? min(1, sqrt(differenceSquares / (4 * totalSquares))) : 0
        let mean = windowRMS / Double(windowCount)
        let deviation = sqrt(max(0, windowRMSSquares / Double(windowCount) - mean * mean))
        let dynamics = mean > 0 ? deviation / (mean + deviation) : 0
        return AudioSummary(
            frames: frames, features: [energy, brightness, dynamics],
            pcmDigest: hex(sha.finalize()))
    }

    private mutating func closeWindow() {
        let rms = sqrt(windowSquares / Double(windowFrames * channels))
        windowRMS += rms
        windowRMSSquares += rms * rms
        windowCount += 1
        windowSquares = 0
        windowFrames = 0
    }

    private func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
