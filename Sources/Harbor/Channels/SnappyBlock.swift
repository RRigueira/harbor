import Foundation

enum SnappyBlock {
    static func decompress(_ data: Data) throws -> Data {
        var pos = 0
        let expected = try varint(data, pos: &pos)
        guard expected <= 64 * 1024 * 1024 else {
            throw SlackDesktopCacheError.decode("Snappy block is too large.")
        }
        var out = Data()
        out.reserveCapacity(Int(expected))
        while pos < data.count {
            let tag = data[pos]
            pos += 1
            switch tag & 3 {
            case 0:
                var length = Int(tag >> 2)
                if length >= 60 {
                    let extra = length - 59
                    length = try littleEndian(data, pos: pos, width: extra)
                    pos += extra
                }
                length += 1
                guard pos + length <= data.count else {
                    throw SlackDesktopCacheError.decode("Snappy literal runs past the input.")
                }
                out.append(data[pos..<(pos + length)])
                pos += length
            case 1:
                let length = 4 + Int((tag >> 2) & 7)
                guard pos < data.count else {
                    throw SlackDesktopCacheError.decode("Snappy copy is truncated.")
                }
                let offset = (Int(tag >> 5) << 8) | Int(data[pos])
                pos += 1
                try copy(length: length, offset: offset, into: &out)
            case 2:
                let offset = try littleEndian(data, pos: pos, width: 2)
                pos += 2
                try copy(length: Int(tag >> 2) + 1, offset: offset, into: &out)
            default:
                let offset = try littleEndian(data, pos: pos, width: 4)
                pos += 4
                try copy(length: Int(tag >> 2) + 1, offset: offset, into: &out)
            }
        }
        guard out.count == Int(expected) else {
            throw SlackDesktopCacheError.decode("Snappy output length did not match the header.")
        }
        return out
    }

    private static func copy(length: Int, offset: Int, into out: inout Data) throws {
        guard offset > 0, offset <= out.count else {
            throw SlackDesktopCacheError.decode("Snappy copy offset is out of range.")
        }
        let start = out.count - offset
        for i in 0..<length {
            out.append(out[start + i])
        }
    }

    static func varint(_ data: Data, pos: inout Int) throws -> UInt64 {
        var result: UInt64 = 0
        var shift = 0
        while true {
            guard pos < data.count else {
                throw SlackDesktopCacheError.decode("Truncated varint.")
            }
            let byte = data[pos]
            pos += 1
            if shift < 64 {
                result |= UInt64(byte & 0x7F) << shift
            }
            if byte < 0x80 { return result }
            shift += 7
            if shift > 70 {
                throw SlackDesktopCacheError.decode("Varint is too long.")
            }
        }
    }

    private static func littleEndian(_ data: Data, pos: Int, width: Int) throws -> Int {
        guard width > 0, pos + width <= data.count else {
            throw SlackDesktopCacheError.decode("Snappy tag runs past the input.")
        }
        var value = 0
        for i in (0..<width).reversed() {
            value = (value << 8) | Int(data[pos + i])
        }
        return value
    }
}
