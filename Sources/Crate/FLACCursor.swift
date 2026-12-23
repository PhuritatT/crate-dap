import Foundation

/// A bounded metadata block or slice. Offsets stay in the input's coordinate system
/// so the repair writer can patch a comment count without rebuilding the other fields.
struct FLACCursor {
    private let data: Data
    private let truncated: Error
    private(set) var offset: Int
    var remaining: Int { data.endIndex - offset }

    init(_ data: Data, truncated: Error) {
        self.data = data
        self.truncated = truncated
        offset = data.startIndex
    }

    mutating func skip(_ count: Int) throws {
        guard count >= 0, count <= remaining else { throw truncated }
        offset += count
    }

    mutating func take(_ count: Int) throws -> Data {
        let start = offset
        try skip(count)
        return data[start..<offset]
    }

    mutating func uint32(littleEndian: Bool = false) throws -> UInt32 {
        let bytes = try take(4)
        if littleEndian {
            return bytes.reversed().reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }
        return bytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }
}
