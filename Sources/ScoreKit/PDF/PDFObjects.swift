import CoreGraphics
import Foundation

/// Typed read access to a `CGPDFDictionaryRef`.
///
/// The references stay valid as long as the document they come from is alive; the extractor holds
/// the document for the whole extraction.
struct PDFDictionary {
    let ref: CGPDFDictionaryRef

    func number(_ key: String) -> Double? {
        var value: CGPDFReal = 0
        return CGPDFDictionaryGetNumber(ref, key, &value) ? Double(value) : nil
    }

    /// A number that is a whole number within the range of `Int`.
    func integer(_ key: String) -> Int? {
        number(key).flatMap { Int(exactly: $0) }
    }

    func name(_ key: String) -> String? {
        var value: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(ref, key, &value), let value else { return nil }
        return String(cString: value)
    }

    func dictionary(_ key: String) -> PDFDictionary? {
        var value: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(ref, key, &value), let value {
            return PDFDictionary(ref: value)
        }
        // Streams such as form XObjects or embedded CMaps carry their dictionary inside.
        return stream(key)?.dictionary
    }

    func array(_ key: String) -> PDFArray? {
        var value: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(ref, key, &value), let value else { return nil }
        return PDFArray(ref: value)
    }

    func stream(_ key: String) -> PDFStream? {
        var value: CGPDFStreamRef?
        guard CGPDFDictionaryGetStream(ref, key, &value), let value else { return nil }
        return PDFStream(ref: value)
    }
}

/// Typed read access to a `CGPDFArrayRef`.
struct PDFArray {
    let ref: CGPDFArrayRef

    var count: Int { CGPDFArrayGetCount(ref) }

    func number(at index: Int) -> Double? {
        var value: CGPDFReal = 0
        return CGPDFArrayGetNumber(ref, index, &value) ? Double(value) : nil
    }

    /// A number that is a whole number within the range of `Int`.
    func integer(at index: Int) -> Int? {
        number(at: index).flatMap { Int(exactly: $0) }
    }

    func name(at index: Int) -> String? {
        var value: UnsafePointer<CChar>?
        guard CGPDFArrayGetName(ref, index, &value), let value else { return nil }
        return String(cString: value)
    }

    func array(at index: Int) -> PDFArray? {
        var value: CGPDFArrayRef?
        guard CGPDFArrayGetArray(ref, index, &value), let value else { return nil }
        return PDFArray(ref: value)
    }

    func dictionary(at index: Int) -> PDFDictionary? {
        var value: CGPDFDictionaryRef?
        guard CGPDFArrayGetDictionary(ref, index, &value), let value else { return nil }
        return PDFDictionary(ref: value)
    }

    func string(at index: Int) -> [UInt8]? {
        var value: CGPDFStringRef?
        guard CGPDFArrayGetString(ref, index, &value), let value else { return nil }
        return PDFString.bytes(of: value)
    }

    /// All elements as numbers, or `nil` when any element is not a number.
    var numbers: [Double]? {
        var result: [Double] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            guard let value = number(at: index) else { return nil }
            result.append(value)
        }
        return result
    }
}

/// Typed read access to a `CGPDFStreamRef`.
struct PDFStream {
    let ref: CGPDFStreamRef

    var dictionary: PDFDictionary? {
        CGPDFStreamGetDictionary(ref).map(PDFDictionary.init)
    }

    /// The decoded stream data, or `nil` for image data CoreGraphics leaves encoded.
    var data: Data? {
        var format = CGPDFDataFormat.raw
        guard let data = CGPDFStreamCopyData(ref, &format), format == .raw else { return nil }
        return data as Data
    }
}

enum PDFString {
    static func bytes(of string: CGPDFStringRef) -> [UInt8] {
        guard let pointer = CGPDFStringGetBytePtr(string) else { return [] }
        return Array(UnsafeBufferPointer(start: pointer, count: CGPDFStringGetLength(string)))
    }
}

/// Typed read access to a `CGPDFObjectRef` of unknown type, such as a resource.
///
/// A wrapper rather than an extension, because `CGPDFObjectRef` is just `OpaquePointer`.
struct PDFObject {
    let ref: CGPDFObjectRef

    var dictionary: PDFDictionary? {
        var value: CGPDFDictionaryRef?
        if CGPDFObjectGetValue(ref, .dictionary, &value), let value {
            return PDFDictionary(ref: value)
        }
        return stream?.dictionary
    }

    var stream: PDFStream? {
        var value: CGPDFStreamRef?
        guard CGPDFObjectGetValue(ref, .stream, &value), let value else { return nil }
        return PDFStream(ref: value)
    }

    var array: PDFArray? {
        var value: CGPDFArrayRef?
        guard CGPDFObjectGetValue(ref, .array, &value), let value else { return nil }
        return PDFArray(ref: value)
    }
}
