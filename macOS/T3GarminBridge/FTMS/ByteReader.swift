// Little-endian byte reader used by every Bluetooth SIG characteristic parser.
// All multi-byte GATT values are little-endian (Bluetooth Core Spec Vol 3 Part G).

public enum FTMSParseError: Error, Equatable, CustomStringConvertible, Sendable {
    /// The characteristic value was empty.
    case empty
    /// A field indicated by the flags did not fit in the remaining bytes.
    case truncated(field: String, needed: Int, available: Int, offset: Int)
    /// A value that must come from a fixed table was not recognised.
    case unknownOpCode(UInt8)

    public var description: String {
        switch self {
        case .empty:
            return "empty characteristic value"
        case let .truncated(field, needed, available, offset):
            return "truncated packet: field '\(field)' needs \(needed) byte(s) at offset \(offset), only \(available) available"
        case let .unknownOpCode(op):
            return String(format: "unknown op code 0x%02X", op)
        }
    }
}

public struct ByteReader {
    public let bytes: [UInt8]
    public private(set) var offset: Int = 0

    public init(_ bytes: [UInt8]) { self.bytes = bytes }

    public var remaining: Int { bytes.count - offset }

    /// Throws `.truncated` unless `count` more bytes are available.
    public func ensure(_ count: Int, _ field: String) throws {
        try require(count, field)
    }

    private func require(_ count: Int, _ field: String) throws {
        if remaining < count {
            throw FTMSParseError.truncated(field: field, needed: count, available: remaining, offset: offset)
        }
    }

    public mutating func uint8(_ field: String) throws -> UInt8 {
        try require(1, field)
        defer { offset += 1 }
        return bytes[offset]
    }

    public mutating func uint16(_ field: String) throws -> UInt16 {
        try require(2, field)
        defer { offset += 2 }
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    public mutating func int16(_ field: String) throws -> Int16 {
        Int16(bitPattern: try uint16(field))
    }

    public mutating func uint24(_ field: String) throws -> UInt32 {
        try require(3, field)
        defer { offset += 3 }
        return UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8) | (UInt32(bytes[offset + 2]) << 16)
    }

    public mutating func uint32(_ field: String) throws -> UInt32 {
        try require(4, field)
        defer { offset += 4 }
        return UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
    }
}

/// Little-endian writer. Used only by the simulator / mock treadmill to
/// produce packets; the live application never writes to the treadmill.
public struct ByteWriter {
    public private(set) var bytes: [UInt8] = []
    public init() {}
    public mutating func uint8(_ v: UInt8) { bytes.append(v) }
    public mutating func uint16(_ v: UInt16) { bytes.append(UInt8(v & 0xFF)); bytes.append(UInt8(v >> 8)) }
    public mutating func int16(_ v: Int16) { uint16(UInt16(bitPattern: v)) }
    public mutating func uint24(_ v: UInt32) {
        bytes.append(UInt8(v & 0xFF)); bytes.append(UInt8((v >> 8) & 0xFF)); bytes.append(UInt8((v >> 16) & 0xFF))
    }
}

public enum Hex {
    /// Uppercase, no separators: [0x0C, 0x04] -> "0C04"
    public static func encode(_ bytes: [UInt8]) -> String {
        let digits = Array("0123456789ABCDEF")
        var out = ""
        out.reserveCapacity(bytes.count * 2)
        for b in bytes {
            out.append(digits[Int(b >> 4)])
            out.append(digits[Int(b & 0x0F)])
        }
        return out
    }

    /// Accepts "0C04", "0c 04", "0C:04", "0x0C04", "<0c04>" (CoreBluetooth description style).
    public static func decode(_ string: String) -> [UInt8]? {
        var s = string.lowercased()
        if s.hasPrefix("0x") { s.removeFirst(2) }
        let cleaned = s.filter { !" :-<>\n\t".contains($0) }
        guard cleaned.count % 2 == 0 else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(cleaned.count / 2)
        var it = cleaned.makeIterator()
        while let hi = it.next(), let lo = it.next() {
            guard let h = hi.hexDigitValue, let l = lo.hexDigitValue else { return nil }
            out.append(UInt8(h << 4 | l))
        }
        return out
    }
}
