import Foundation

/// Minimal read-only MessagePack decoder: Lightroom's catalog stores each record in this format.
public enum MsgPack {
    public enum Failure: Error { case truncated, unsupported(UInt8), tooDeep }

    public static func decode(_ data: Data) throws -> Any {
        var reader = Reader(bytes: [UInt8](data))
        return try reader.value(depth: 0)
    }

    private struct Reader {
        let bytes: [UInt8]
        var i = 0

        mutating func take(_ n: Int) throws -> ArraySlice<UInt8> {
            guard n >= 0, n <= bytes.count - i else { throw Failure.truncated }
            defer { i += n }
            return bytes[i..<i + n]
        }
        mutating func uint(_ n: Int) throws -> UInt64 {
            try take(n).reduce(0) { $0 << 8 | UInt64($1) }
        }
        mutating func string(_ n: Int) throws -> Any { String(decoding: try take(n), as: UTF8.self) }
        mutating func array(_ n: Int, _ depth: Int) throws -> Any {
            var out: [Any] = []
            for _ in 0..<n { out.append(try value(depth: depth + 1)) }
            return out
        }
        mutating func map(_ n: Int, _ depth: Int) throws -> Any {
            var out: [String: Any] = [:]
            for _ in 0..<n {
                let key = try value(depth: depth + 1)
                out["\(key)"] = try value(depth: depth + 1)
            }
            return out
        }

        mutating func value(depth: Int) throws -> Any {
            guard depth < 64 else { throw Failure.tooDeep }
            let t = try take(1).first!
            switch t {
            case 0x00...0x7f: return Int(t)
            case 0x80...0x8f: return try map(Int(t & 0x0f), depth)
            case 0x90...0x9f: return try array(Int(t & 0x0f), depth)
            case 0xa0...0xbf: return try string(Int(t & 0x1f))
            case 0xc0: return NSNull()
            case 0xc2: return false
            case 0xc3: return true
            case 0xc4, 0xc5, 0xc6: return Data(try take(Int(try uint(1 << Int(t - 0xc4)))))
            case 0xc7, 0xc8, 0xc9:
                let n = Int(try uint(1 << Int(t - 0xc7)))
                return Data(try take(n + 1))
            case 0xca: return Double(Float(bitPattern: UInt32(try uint(4))))
            case 0xcb: return Double(bitPattern: try uint(8))
            case 0xcc, 0xcd, 0xce, 0xcf:
                let v = try uint(1 << Int(t - 0xcc))
                return Int(exactly: v) ?? Int.max
            case 0xd0: return Int(Int8(bitPattern: UInt8(try uint(1))))
            case 0xd1: return Int(Int16(bitPattern: UInt16(try uint(2))))
            case 0xd2: return Int(Int32(bitPattern: UInt32(try uint(4))))
            case 0xd3: return Int(Int64(bitPattern: try uint(8)))
            case 0xd4...0xd8: return Data(try take((1 << Int(t - 0xd4)) + 1))
            case 0xd9, 0xda, 0xdb: return try string(Int(try uint(1 << Int(t - 0xd9))))
            case 0xdc, 0xdd: return try array(Int(try uint(t == 0xdc ? 2 : 4)), depth)
            case 0xde, 0xdf: return try map(Int(try uint(t == 0xde ? 2 : 4)), depth)
            case 0xe0...0xff: return Int(Int8(bitPattern: t))
            default: throw Failure.unsupported(t)
            }
        }
    }
}
