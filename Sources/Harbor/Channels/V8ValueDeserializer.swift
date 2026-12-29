import Foundation

enum SlackCacheValue {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case bytes(Int)
    case array([SlackCacheValue])
    case object([String: SlackCacheValue])

    var object: [String: SlackCacheValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    var array: [SlackCacheValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    var string: String? {
        switch self {
        case .string(let value): return value
        case .int(let value): return String(value)
        default: return nil
        }
    }

    var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var int: Int? {
        switch self {
        case .int(let value): return Int(value)
        case .double(let value): return Int(exactly: value.rounded(.towardZero))
        case .string(let value): return Int(value)
        default: return nil
        }
    }

    var double: Double? {
        switch self {
        case .double(let value): return value
        case .int(let value): return Double(value)
        case .string(let value): return Double(value)
        default: return nil
        }
    }

    subscript(_ key: String) -> SlackCacheValue? {
        object?[key]
    }
}

enum V8ValueDeserializer {
    static func decode(_ data: Data) throws -> SlackCacheValue {
        var parser = Parser(data: data)
        return try parser.readValue()
    }

    private final class Box {
        var value: SlackCacheValue?
    }

    private struct Parser {
        let data: Data
        var pos = 0
        var version: UInt64 = 0
        var objects: [Box] = []
        var depth = 0
        let maxDepth = 500

        mutating func readValue() throws -> SlackCacheValue {
            if peekByte() == 0xFF {
                pos += 1
                version = try SnappyBlock.varint(data, pos: &pos)
            }
            return try readObject()
        }

        mutating func readObject() throws -> SlackCacheValue {
            depth += 1
            defer { depth -= 1 }
            guard depth <= maxDepth else {
                throw SlackDesktopCacheError.decode("V8 value nested too deeply.")
            }
            var value = try readObjectInternal()
            if case .bytes(let length) = value, peekTag() == UInt8(ascii: "V") {
                _ = try tag()
                value = try readView(length)
            }
            return value
        }

        mutating func readObjectInternal() throws -> SlackCacheValue {
            var current = try tag()
            while current == UInt8(ascii: "?") {
                _ = try SnappyBlock.varint(data, pos: &pos)
                current = try tag()
            }
            switch current {
            case UInt8(ascii: "_"), UInt8(ascii: "0"), UInt8(ascii: "-"):
                return .null
            case UInt8(ascii: "T"):
                return .bool(true)
            case UInt8(ascii: "F"):
                return .bool(false)
            case UInt8(ascii: "I"):
                let raw = try SnappyBlock.varint(data, pos: &pos)
                let zigzag = Int64(bitPattern: (raw >> 1) ^ (0 &- (raw & 1)))
                return .int(zigzag)
            case UInt8(ascii: "U"):
                return .int(Int64(try SnappyBlock.varint(data, pos: &pos)))
            case UInt8(ascii: "N"):
                return cleanDouble(try double())
            case UInt8(ascii: "Z"):
                return try readBigInt()
            case UInt8(ascii: "\""):
                let length = try length()
                let bytes = try take(length)
                return .string(String(bytes.map { Character(UnicodeScalar($0)) }))
            case UInt8(ascii: "S"):
                let length = try length()
                return .string(String(decoding: try take(length), as: UTF8.self))
            case UInt8(ascii: "c"):
                let length = try length()
                let bytes = try take(length)
                var units: [UInt16] = []
                units.reserveCapacity(bytes.count / 2)
                var i = bytes.startIndex
                while i + 1 < bytes.endIndex {
                    let lo = UInt16(bytes[i])
                    let hi = UInt16(bytes[i + 1]) << 8
                    units.append(lo | hi)
                    i += 2
                }
                return .string(String(utf16CodeUnits: units, count: units.count))
            case UInt8(ascii: "^"):
                let id = try length()
                guard id < objects.count, let value = objects[id].value else {
                    throw SlackDesktopCacheError.decode("V8 reference points at an unknown object.")
                }
                return value
            case UInt8(ascii: "o"):
                return try readJSObject()
            case UInt8(ascii: "A"):
                return try readDenseArray()
            case UInt8(ascii: "a"):
                return try readSparseArray()
            case UInt8(ascii: "D"), UInt8(ascii: "n"):
                return remember(cleanDouble(try double()))
            case UInt8(ascii: "y"):
                return remember(.bool(true))
            case UInt8(ascii: "x"):
                return remember(.bool(false))
            case UInt8(ascii: "z"):
                return remember(try readBigInt())
            case UInt8(ascii: "s"):
                let id = newId()
                let value = try readObject()
                objects[id].value = value
                return value
            case UInt8(ascii: "R"):
                let id = newId()
                let pattern = try readObject()
                let flags = try SnappyBlock.varint(data, pos: &pos)
                let value = SlackCacheValue.object([
                    "__regexp__": pattern,
                    "flags": .int(Int64(flags)),
                ])
                objects[id].value = value
                return value
            case UInt8(ascii: ";"):
                return try readMap()
            case UInt8(ascii: "'"):
                return try readSet()
            case UInt8(ascii: "B"):
                let id = newId()
                let length = try length()
                _ = try take(length)
                objects[id].value = .bytes(length)
                return .bytes(length)
            case UInt8(ascii: "~"):
                let id = newId()
                let length = try length()
                _ = try SnappyBlock.varint(data, pos: &pos)
                _ = try take(length)
                objects[id].value = .bytes(length)
                return .bytes(length)
            case UInt8(ascii: "r"):
                return try readError()
            default:
                throw SlackDesktopCacheError.decode("Unsupported V8 tag.")
            }
        }

        mutating func readJSObject() throws -> SlackCacheValue {
            let id = newId()
            var map: [String: SlackCacheValue] = [:]
            objects[id].value = .object(map)
            try readProperties(&map, end: UInt8(ascii: "{"))
            _ = try SnappyBlock.varint(data, pos: &pos)
            let value = SlackCacheValue.object(map)
            objects[id].value = value
            return value
        }

        mutating func readDenseArray() throws -> SlackCacheValue {
            let id = newId()
            let count = try length()
            // Every element takes at least one byte.
            guard count <= data.count - pos else {
                throw SlackDesktopCacheError.decode("V8 array is longer than the input.")
            }
            var items: [SlackCacheValue] = []
            items.reserveCapacity(count)
            objects[id].value = .array(items)
            for _ in 0..<count {
                if try consumeTag(UInt8(ascii: "-")) {
                    items.append(.null)
                } else {
                    items.append(try readObject())
                }
            }
            var extra: [String: SlackCacheValue] = [:]
            try readProperties(&extra, end: UInt8(ascii: "$"))
            _ = try SnappyBlock.varint(data, pos: &pos)
            _ = try SnappyBlock.varint(data, pos: &pos)
            let value = SlackCacheValue.array(items)
            objects[id].value = value
            return value
        }

        mutating func readSparseArray() throws -> SlackCacheValue {
            let id = newId()
            let count = try length()
            var entries: [String: SlackCacheValue] = [:]
            objects[id].value = .object(entries)
            try readProperties(&entries, end: UInt8(ascii: "@"))
            _ = try SnappyBlock.varint(data, pos: &pos)
            _ = try SnappyBlock.varint(data, pos: &pos)
            let numeric = entries.keys.allSatisfy { !$0.isEmpty && $0.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) }
            if count <= 100_000, numeric {
                var items = Array(repeating: SlackCacheValue.null, count: count)
                for (key, value) in entries {
                    if let index = Int(key), index < count {
                        items[index] = value
                    }
                }
                let list = SlackCacheValue.array(items)
                objects[id].value = list
                return list
            }
            let value = SlackCacheValue.object(entries)
            objects[id].value = value
            return value
        }

        mutating func readMap() throws -> SlackCacheValue {
            let id = newId()
            var map: [String: SlackCacheValue] = [:]
            objects[id].value = .object(map)
            while try !consumeTag(UInt8(ascii: ":")) {
                let key = propertyKey(try readObject())
                map[key] = try readObject()
            }
            _ = try SnappyBlock.varint(data, pos: &pos)
            let value = SlackCacheValue.object(map)
            objects[id].value = value
            return value
        }

        mutating func readSet() throws -> SlackCacheValue {
            let id = newId()
            var items: [SlackCacheValue] = []
            objects[id].value = .array(items)
            while try !consumeTag(UInt8(ascii: ",")) {
                items.append(try readObject())
            }
            _ = try SnappyBlock.varint(data, pos: &pos)
            let value = SlackCacheValue.array(items)
            objects[id].value = value
            return value
        }

        mutating func readView(_ bufferLength: Int) throws -> SlackCacheValue {
            let id = newId()
            _ = try SnappyBlock.varint(data, pos: &pos)
            let offset = try length()
            let length = try length()
            if version >= 14 {
                _ = try SnappyBlock.varint(data, pos: &pos)
            }
            let value = SlackCacheValue.bytes(min(length, max(0, bufferLength - offset)))
            objects[id].value = value
            return value
        }

        mutating func readError() throws -> SlackCacheValue {
            let id = newId()
            var error: [String: SlackCacheValue] = ["__error__": .bool(true)]
            while true {
                let current = try tag()
                switch current {
                case UInt8(ascii: "."):
                    let value = SlackCacheValue.object(error)
                    objects[id].value = value
                    return value
                case UInt8(ascii: "E"), UInt8(ascii: "K"), UInt8(ascii: "R"), UInt8(ascii: "F"),
                     UInt8(ascii: "S"), UInt8(ascii: "T"), UInt8(ascii: "U"):
                    error["kind"] = .string(String(UnicodeScalar(current)))
                case UInt8(ascii: "m"):
                    error["message"] = try readObject()
                case UInt8(ascii: "s"):
                    error["stack"] = try readObject()
                case UInt8(ascii: "c"):
                    error["cause"] = try readObject()
                default:
                    throw SlackDesktopCacheError.decode("Unknown V8 error tag.")
                }
            }
        }

        mutating func readProperties(_ target: inout [String: SlackCacheValue], end: UInt8) throws {
            while try !consumeTag(end) {
                let key = propertyKey(try readObject())
                target[key] = try readObject()
            }
        }

        mutating func readBigInt() throws -> SlackCacheValue {
            let bitfield = try SnappyBlock.varint(data, pos: &pos)
            let length = Int(bitfield >> 1)
            let digits = try take(length)
            let negative = bitfield & 1 == 1
            if digits.dropFirst(8).allSatisfy({ $0 == 0 }) {
                var raw: UInt64 = 0
                for (index, byte) in digits.prefix(8).enumerated() {
                    raw |= UInt64(byte) << (8 * index)
                }
                if raw <= UInt64(Int64.max) {
                    let value = Int64(raw)
                    return .int(negative ? -value : value)
                }
            }
            var magnitude = 0.0
            for byte in digits.reversed() {
                magnitude = magnitude * 256 + Double(byte)
            }
            return cleanDouble(negative ? -magnitude : magnitude)
        }

        mutating func newId() -> Int {
            objects.append(Box())
            return objects.count - 1
        }

        mutating func remember(_ value: SlackCacheValue) -> SlackCacheValue {
            let id = newId()
            objects[id].value = value
            return value
        }

        mutating func tag() throws -> UInt8 {
            while true {
                let byte = try nextByte()
                if byte != 0 { return byte }
            }
        }

        func peekTag() -> UInt8? {
            var index = pos
            while index < data.count, data[index] == 0 {
                index += 1
            }
            return index < data.count ? data[index] : nil
        }

        mutating func consumeTag(_ expected: UInt8) throws -> Bool {
            if peekTag() == expected {
                _ = try tag()
                return true
            }
            return false
        }

        mutating func length() throws -> Int {
            let value = try SnappyBlock.varint(data, pos: &pos)
            guard value <= UInt64(UInt32.max) else {
                throw SlackDesktopCacheError.decode("V8 length is out of range.")
            }
            return Int(value)
        }

        mutating func double() throws -> Double {
            let bytes = try take(8)
            var raw: UInt64 = 0
            for (index, byte) in bytes.enumerated() {
                raw |= UInt64(byte) << (8 * index)
            }
            return Double(bitPattern: raw)
        }

        mutating func take(_ length: Int) throws -> Data {
            guard length >= 0, length <= data.count - pos else {
                throw SlackDesktopCacheError.decode("V8 value runs past the input.")
            }
            let slice = data[pos..<(pos + length)]
            pos += length
            return Data(slice)
        }

        mutating func nextByte() throws -> UInt8 {
            guard pos < data.count else {
                throw SlackDesktopCacheError.decode("Unexpected end of V8 stream.")
            }
            let byte = data[pos]
            pos += 1
            return byte
        }

        func peekByte() -> UInt8? {
            pos < data.count ? data[pos] : nil
        }

        func propertyKey(_ key: SlackCacheValue) -> String {
            switch key {
            case .string(let value): return value
            case .int(let value): return String(value)
            case .double(let value): return String(value)
            case .bool(let value): return value ? "true" : "false"
            case .null: return "null"
            case .bytes, .array, .object: return "[object]"
            }
        }

        func cleanDouble(_ value: Double) -> SlackCacheValue {
            guard value.isFinite else { return .null }
            if value.rounded() == value, abs(value) < 9_007_199_254_740_992 {
                return .int(Int64(value))
            }
            return .double(value)
        }
    }
}
