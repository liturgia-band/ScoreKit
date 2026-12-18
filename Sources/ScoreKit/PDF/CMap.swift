import Foundation

/// A character code of one to four bytes, as read from a string with a CMap's code space.
struct CharacterCode: Hashable {
    var value: UInt32
    var length: Int
}

/// An embedded CMap: either an encoding (codes to CIDs) or a `/ToUnicode` map (codes to text).
///
/// Only the parts PDF fonts use are read: code space ranges, `cidchar`/`cidrange` and
/// `bfchar`/`bfrange`. `usecmap` is ignored, since embedded maps rarely build on predefined ones.
struct CMap {
    private struct CodeSpace {
        var low: [UInt8]
        var high: [UInt8]

        func contains(_ bytes: ArraySlice<UInt8>) -> Bool {
            guard bytes.count == low.count else { return false }
            for (offset, byte) in bytes.enumerated() where byte < low[offset] || byte > high[offset] {
                return false
            }
            return true
        }
    }

    private struct CIDRange {
        var low: UInt32
        var high: UInt32
        var length: Int
        var cid: UInt32
    }

    private var codeSpaces: [CodeSpace] = []
    private var cidRanges: [CIDRange] = []
    private var text: [CharacterCode: String] = [:]

    /// The two-byte identity map of the predefined `Identity-H` and `Identity-V` encodings.
    static let identity: CMap = {
        var map = CMap()
        map.codeSpaces = [CodeSpace(low: [0, 0], high: [0xFF, 0xFF])]
        map.cidRanges = [CIDRange(low: 0, high: 0xFFFF, length: 2, cid: 0)]
        return map
    }()

    init() {}

    init(data: Data) {
        var tokens = CMapTokenizer(bytes: Array(data))
        var operands: [CMapTokenizer.Token] = []
        while let token = tokens.next() {
            guard case .keyword(let keyword) = token else {
                operands.append(token)
                continue
            }
            switch keyword {
            case "endcodespacerange":
                for pair in Self.groups(of: 2, in: operands) {
                    if case .hex(let low) = pair[0], case .hex(let high) = pair[1], low.count == high.count, !low.isEmpty {
                        codeSpaces.append(CodeSpace(low: low, high: high))
                    }
                }
            case "endcidrange":
                for triple in Self.groups(of: 3, in: operands) {
                    if case .hex(let low) = triple[0], case .hex(let high) = triple[1], case .number(let cid) = triple[2] {
                        cidRanges.append(CIDRange(
                            low: Self.value(of: low), high: Self.value(of: high), length: low.count, cid: UInt32(max(cid, 0))
                        ))
                    }
                }
            case "endcidchar":
                for pair in Self.groups(of: 2, in: operands) {
                    if case .hex(let code) = pair[0], case .number(let cid) = pair[1] {
                        let value = Self.value(of: code)
                        cidRanges.append(CIDRange(low: value, high: value, length: code.count, cid: UInt32(max(cid, 0))))
                    }
                }
            case "endbfchar":
                for pair in Self.groups(of: 2, in: operands) {
                    if case .hex(let code) = pair[0], let destination = Self.text(of: pair[1]) {
                        text[CharacterCode(value: Self.value(of: code), length: code.count)] = destination
                    }
                }
            case "endbfrange":
                for triple in Self.groups(of: 3, in: operands) {
                    guard case .hex(let lowBytes) = triple[0], case .hex(let highBytes) = triple[1] else { continue }
                    addTextRange(low: Self.value(of: lowBytes), high: Self.value(of: highBytes), length: lowBytes.count, destination: triple[2])
                }
            default:
                break
            }
            operands.removeAll(keepingCapacity: true)
        }
    }

    var isEmpty: Bool { text.isEmpty && cidRanges.isEmpty }

    /// Splits a shown string into codes using the code space ranges.
    func codes(in bytes: [UInt8]) -> [CharacterCode] {
        guard !codeSpaces.isEmpty else {
            return bytes.map { CharacterCode(value: UInt32($0), length: 1) }
        }
        let shortest = codeSpaces.map(\.low.count).min() ?? 1
        var result: [CharacterCode] = []
        var index = 0
        while index < bytes.count {
            var length = 0
            for candidate in 1...4 where index + candidate <= bytes.count {
                if codeSpaces.contains(where: { $0.contains(bytes[index..<index + candidate]) }) {
                    length = candidate
                    break
                }
            }
            // Bytes outside every range still consume the shortest code length, as viewers do.
            if length == 0 {
                length = min(shortest, bytes.count - index)
            }
            result.append(CharacterCode(value: Self.value(of: bytes[index..<index + length]), length: length))
            index += length
        }
        return result
    }

    /// The CID of a code, or `nil` when the map does not cover it.
    func cid(for code: CharacterCode) -> UInt32? {
        for range in cidRanges where range.length == code.length && range.low <= code.value && code.value <= range.high {
            return range.cid + (code.value - range.low)
        }
        return nil
    }

    /// The text of a code. Keys of a `/ToUnicode` map are matched by value when their byte length
    /// differs from the code's, because producers are careless about it.
    func text(for code: CharacterCode) -> String? {
        if let exact = text[code] {
            return exact
        }
        for length in 1...4 where length != code.length {
            if let loose = text[CharacterCode(value: code.value, length: length)] {
                return loose
            }
        }
        return nil
    }

    private mutating func addTextRange(low: UInt32, high: UInt32, length: Int, destination: CMapTokenizer.Token) {
        guard low <= high, high - low < 0x10000 else { return }
        switch destination {
        case .hex(let start):
            var units = Self.utf16Units(of: start)
            guard let last = units.indices.last else { return }
            let base = units[last]
            for value in low...high {
                units[last] = base &+ UInt16(truncatingIfNeeded: value - low)
                text[CharacterCode(value: value, length: length)] = String(decoding: units, as: UTF16.self)
            }
        case .array(let items):
            for (offset, item) in items.enumerated() where low + UInt32(offset) <= high {
                if let destination = Self.text(of: item) {
                    text[CharacterCode(value: low + UInt32(offset), length: length)] = destination
                }
            }
        default:
            break
        }
    }

    private static func groups(of size: Int, in tokens: [CMapTokenizer.Token]) -> [[CMapTokenizer.Token]] {
        stride(from: 0, through: tokens.count - size, by: size).map { Array(tokens[$0..<$0 + size]) }
    }

    private static func value(of bytes: some Collection<UInt8>) -> UInt32 {
        bytes.prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func text(of token: CMapTokenizer.Token) -> String? {
        switch token {
        case .hex(let bytes): String(decoding: utf16Units(of: bytes), as: UTF16.self)
        case .name(let name): GlyphNames.unicode(for: name).map { String(Character($0)) }
        default: nil
        }
    }

    /// Destination strings are UTF-16BE; a lone byte is taken as a code unit of its own.
    private static func utf16Units(of bytes: [UInt8]) -> [UInt16] {
        guard bytes.count.isMultiple(of: 2) else { return bytes.map(UInt16.init) }
        return stride(from: 0, to: bytes.count, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) }
    }
}

/// Splits CMap programs into the tokens that matter for reading them.
struct CMapTokenizer {
    enum Token {
        case hex([UInt8])
        case number(Int)
        case name(String)
        case keyword(String)
        case array([Token])
        case other
    }

    private let bytes: [UInt8]
    private var index = 0

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    mutating func next() -> Token? {
        skipWhitespaceAndComments()
        guard index < bytes.count else { return nil }
        let byte = bytes[index]
        switch byte {
        case UInt8(ascii: "<"):
            if index + 1 < bytes.count, bytes[index + 1] == UInt8(ascii: "<") {
                index += 2
                return .other
            }
            return hexString()
        case UInt8(ascii: ">"):
            index += 1
            return .other
        case UInt8(ascii: "["):
            index += 1
            var items: [Token] = []
            while let token = next() {
                if case .keyword("]") = token { break }
                items.append(token)
            }
            return .array(items)
        case UInt8(ascii: "]"):
            index += 1
            return .keyword("]")
        case UInt8(ascii: "("):
            skipLiteralString()
            return .other
        case UInt8(ascii: "/"):
            index += 1
            return .name(word())
        default:
            let word = word()
            if word.isEmpty {
                index += 1
                return .other
            }
            if let number = Int(word) {
                return .number(number)
            }
            return Double(word) != nil ? .other : .keyword(word)
        }
    }

    private mutating func hexString() -> Token {
        index += 1
        var digits: [UInt8] = []
        while index < bytes.count, bytes[index] != UInt8(ascii: ">") {
            if let digit = Self.hexValue(bytes[index]) {
                digits.append(digit)
            }
            index += 1
        }
        index += 1
        if !digits.count.isMultiple(of: 2) {
            digits.append(0)
        }
        return .hex(stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] })
    }

    private mutating func skipLiteralString() {
        var depth = 0
        while index < bytes.count {
            switch bytes[index] {
            case UInt8(ascii: "\\"): index += 1
            case UInt8(ascii: "("): depth += 1
            case UInt8(ascii: ")"):
                depth -= 1
                if depth == 0 {
                    index += 1
                    return
                }
            default: break
            }
            index += 1
        }
    }

    private mutating func word() -> String {
        let start = index
        while index < bytes.count, !Self.isWhitespace(bytes[index]), !Self.isDelimiter(bytes[index]) {
            index += 1
        }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }

    private mutating func skipWhitespaceAndComments() {
        while index < bytes.count {
            if Self.isWhitespace(bytes[index]) {
                index += 1
            } else if bytes[index] == UInt8(ascii: "%") {
                while index < bytes.count, bytes[index] != 0x0A, bytes[index] != 0x0D {
                    index += 1
                }
            } else {
                return
            }
        }
    }

    private static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 || byte == 0x0C || byte == 0x00
    }

    private static func isDelimiter(_ byte: UInt8) -> Bool {
        "()<>[]{}/%".utf8.contains(byte)
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): byte - UInt8(ascii: "A") + 10
        default: nil
        }
    }
}
