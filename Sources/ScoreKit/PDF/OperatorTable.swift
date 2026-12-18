import CoreGraphics

/// The operands of the operator being handled, popped from the scanner's stack.
///
/// The stack is last in, first out, so operators with several operands pop them in reverse.
struct Operands {
    let scanner: CGPDFScannerRef

    func number() -> Double? {
        var value: CGPDFReal = 0
        return CGPDFScannerPopNumber(scanner, &value) ? Double(value) : nil
    }

    /// The last `count` numbers in the order they were written.
    func numbers(_ count: Int) -> [Double]? {
        var values: [Double] = []
        for _ in 0..<count {
            guard let value = number() else { return nil }
            values.append(value)
        }
        return values.reversed()
    }

    func point() -> CGPoint? {
        numbers(2).map { CGPoint(x: $0[0], y: $0[1]) }
    }

    func name() -> String? {
        var value: UnsafePointer<CChar>?
        guard CGPDFScannerPopName(scanner, &value), let value else { return nil }
        return String(cString: value)
    }

    func string() -> [UInt8]? {
        var value: CGPDFStringRef?
        guard CGPDFScannerPopString(scanner, &value), let value else { return nil }
        return PDFString.bytes(of: value)
    }

    func array() -> PDFArray? {
        var value: CGPDFArrayRef?
        guard CGPDFScannerPopArray(scanner, &value), let value else { return nil }
        return PDFArray(ref: value)
    }
}

/// Handles `g`, `rg` and `k` and their stroking twins, which set a device colour space and colour at once.
private func setDeviceColor(_ scanner: CGPDFScannerRef, _ info: UnsafeMutableRawPointer?, _ space: InkColor.Space, stroking: Bool) {
    guard let components = Operands(scanner: scanner).numbers(space.componentCount) else { return }
    interpreter(info)?.setColor(InkColor(space: space, components: components), stroking: stroking)
}

/// Recovers the interpreter from the `info` pointer of a scanner callback.
private func interpreter(_ info: UnsafeMutableRawPointer?) -> ContentStreamInterpreter? {
    info.map { Unmanaged<ContentStreamInterpreter>.fromOpaque($0).takeUnretainedValue() }
}

extension ContentStreamInterpreter {
    /// The callbacks for every operator the extractor understands. Callbacks are C function
    /// pointers and cannot capture, so each one finds the interpreter through `info`.
    static func makeOperatorTable() -> CGPDFOperatorTableRef? {
        guard let table = CGPDFOperatorTableCreate() else { return nil }
        registerGraphicsOperators(in: table)
        registerPathOperators(in: table)
        registerTextOperators(in: table)
        registerColorOperators(in: table)
        return table
    }

    private static func registerColorOperators(in table: CGPDFOperatorTableRef) {
        CGPDFOperatorTableSetCallback(table, "g") { scanner, info in setDeviceColor(scanner, info, .gray, stroking: false) }
        CGPDFOperatorTableSetCallback(table, "G") { scanner, info in setDeviceColor(scanner, info, .gray, stroking: true) }
        CGPDFOperatorTableSetCallback(table, "rg") { scanner, info in setDeviceColor(scanner, info, .rgb, stroking: false) }
        CGPDFOperatorTableSetCallback(table, "RG") { scanner, info in setDeviceColor(scanner, info, .rgb, stroking: true) }
        CGPDFOperatorTableSetCallback(table, "k") { scanner, info in setDeviceColor(scanner, info, .cmyk, stroking: false) }
        CGPDFOperatorTableSetCallback(table, "K") { scanner, info in setDeviceColor(scanner, info, .cmyk, stroking: true) }
        CGPDFOperatorTableSetCallback(table, "cs") { scanner, info in
            guard let name = Operands(scanner: scanner).name() else { return }
            interpreter(info)?.setColorSpace(named: name, stroking: false)
        }
        CGPDFOperatorTableSetCallback(table, "CS") { scanner, info in
            guard let name = Operands(scanner: scanner).name() else { return }
            interpreter(info)?.setColorSpace(named: name, stroking: true)
        }
        for name in ["sc", "scn"] {
            CGPDFOperatorTableSetCallback(table, name) { scanner, info in interpreter(info)?.setColor(from: Operands(scanner: scanner), stroking: false) }
        }
        for name in ["SC", "SCN"] {
            CGPDFOperatorTableSetCallback(table, name) { scanner, info in interpreter(info)?.setColor(from: Operands(scanner: scanner), stroking: true) }
        }
    }



    private static func registerGraphicsOperators(in table: CGPDFOperatorTableRef) {
        CGPDFOperatorTableSetCallback(table, "q") { _, info in interpreter(info)?.saveState() }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in interpreter(info)?.restoreState() }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            guard let matrix = Operands(scanner: scanner).numbers(6).flatMap(CGAffineTransform.init(pdfValues:)) else { return }
            interpreter(info)?.concatenate(matrix)
        }
        CGPDFOperatorTableSetCallback(table, "w") { scanner, info in
            guard let width = Operands(scanner: scanner).number() else { return }
            interpreter(info)?.state.lineWidth = width
        }
        CGPDFOperatorTableSetCallback(table, "d") { scanner, info in
            let operands = Operands(scanner: scanner)
            guard let phase = operands.number(), let lengths = operands.array() else { return }
            interpreter(info)?.state.dash = LineDash(lengths: lengths, phase: phase)
        }
        CGPDFOperatorTableSetCallback(table, "gs") { scanner, info in
            guard let name = Operands(scanner: scanner).name() else { return }
            interpreter(info)?.applyGraphicsStateParameters(named: name)
        }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
            guard let name = Operands(scanner: scanner).name() else { return }
            interpreter(info)?.drawXObject(named: name)
        }
    }

    private static func registerPathOperators(in table: CGPDFOperatorTableRef) {
        CGPDFOperatorTableSetCallback(table, "m") { scanner, info in
            guard let point = Operands(scanner: scanner).point() else { return }
            interpreter(info)?.path.move(to: point)
        }
        CGPDFOperatorTableSetCallback(table, "l") { scanner, info in
            guard let point = Operands(scanner: scanner).point() else { return }
            interpreter(info)?.path.line(to: point)
        }
        CGPDFOperatorTableSetCallback(table, "c") { scanner, info in
            guard let values = Operands(scanner: scanner).numbers(6) else { return }
            interpreter(info)?.path.curve(
                control1: CGPoint(x: values[0], y: values[1]),
                control2: CGPoint(x: values[2], y: values[3]),
                to: CGPoint(x: values[4], y: values[5])
            )
        }
        CGPDFOperatorTableSetCallback(table, "v") { scanner, info in
            guard let values = Operands(scanner: scanner).numbers(4) else { return }
            interpreter(info)?.path.curve(control2: CGPoint(x: values[0], y: values[1]), to: CGPoint(x: values[2], y: values[3]))
        }
        CGPDFOperatorTableSetCallback(table, "y") { scanner, info in
            guard let values = Operands(scanner: scanner).numbers(4) else { return }
            interpreter(info)?.path.curve(control1: CGPoint(x: values[0], y: values[1]), toEnd: CGPoint(x: values[2], y: values[3]))
        }
        CGPDFOperatorTableSetCallback(table, "h") { _, info in interpreter(info)?.path.close() }
        CGPDFOperatorTableSetCallback(table, "re") { scanner, info in
            guard let values = Operands(scanner: scanner).numbers(4) else { return }
            interpreter(info)?.path.rectangle(x: values[0], y: values[1], width: values[2], height: values[3])
        }

        CGPDFOperatorTableSetCallback(table, "S") { _, info in interpreter(info)?.paintPath(fill: false, stroke: true, close: false) }
        CGPDFOperatorTableSetCallback(table, "s") { _, info in interpreter(info)?.paintPath(fill: false, stroke: true, close: true) }
        CGPDFOperatorTableSetCallback(table, "f") { _, info in interpreter(info)?.paintPath(fill: true, stroke: false, close: false) }
        CGPDFOperatorTableSetCallback(table, "F") { _, info in interpreter(info)?.paintPath(fill: true, stroke: false, close: false) }
        CGPDFOperatorTableSetCallback(table, "f*") { _, info in interpreter(info)?.paintPath(fill: true, stroke: false, close: false) }
        CGPDFOperatorTableSetCallback(table, "B") { _, info in interpreter(info)?.paintPath(fill: true, stroke: true, close: false) }
        CGPDFOperatorTableSetCallback(table, "B*") { _, info in interpreter(info)?.paintPath(fill: true, stroke: true, close: false) }
        CGPDFOperatorTableSetCallback(table, "b") { _, info in interpreter(info)?.paintPath(fill: true, stroke: true, close: true) }
        CGPDFOperatorTableSetCallback(table, "b*") { _, info in interpreter(info)?.paintPath(fill: true, stroke: true, close: true) }
        // `W` and `W*` only mark the path as a clip for the next painting operator, which is not
        // reported; `n` ends a path without painting it, typically right after `W`.
        CGPDFOperatorTableSetCallback(table, "n") { _, info in interpreter(info)?.endPath() }
    }

    private static func registerTextOperators(in table: CGPDFOperatorTableRef) {
        CGPDFOperatorTableSetCallback(table, "BT") { _, info in interpreter(info)?.beginText() }
        CGPDFOperatorTableSetCallback(table, "Tf") { scanner, info in
            let operands = Operands(scanner: scanner)
            guard let size = operands.number(), let name = operands.name(), let interpreter = interpreter(info) else { return }
            interpreter.state.text.font = interpreter.font(named: name)
            interpreter.state.text.fontSize = size
        }
        CGPDFOperatorTableSetCallback(table, "Tc") { scanner, info in
            guard let value = Operands(scanner: scanner).number() else { return }
            interpreter(info)?.state.text.characterSpacing = value
        }
        CGPDFOperatorTableSetCallback(table, "Tw") { scanner, info in
            guard let value = Operands(scanner: scanner).number() else { return }
            interpreter(info)?.state.text.wordSpacing = value
        }
        CGPDFOperatorTableSetCallback(table, "Tz") { scanner, info in
            guard let value = Operands(scanner: scanner).number() else { return }
            interpreter(info)?.state.text.horizontalScaling = value / 100
        }
        CGPDFOperatorTableSetCallback(table, "TL") { scanner, info in
            guard let value = Operands(scanner: scanner).number() else { return }
            interpreter(info)?.state.text.leading = value
        }
        CGPDFOperatorTableSetCallback(table, "Ts") { scanner, info in
            guard let value = Operands(scanner: scanner).number() else { return }
            interpreter(info)?.state.text.rise = value
        }
        CGPDFOperatorTableSetCallback(table, "Td") { scanner, info in
            guard let offset = Operands(scanner: scanner).point() else { return }
            interpreter(info)?.moveTextLine(x: offset.x, y: offset.y)
        }
        CGPDFOperatorTableSetCallback(table, "TD") { scanner, info in
            guard let offset = Operands(scanner: scanner).point(), let interpreter = interpreter(info) else { return }
            interpreter.state.text.leading = -offset.y
            interpreter.moveTextLine(x: offset.x, y: offset.y)
        }
        CGPDFOperatorTableSetCallback(table, "Tm") { scanner, info in
            guard let matrix = Operands(scanner: scanner).numbers(6).flatMap(CGAffineTransform.init(pdfValues:)) else { return }
            interpreter(info)?.setTextMatrix(matrix)
        }
        CGPDFOperatorTableSetCallback(table, "T*") { _, info in interpreter(info)?.nextTextLine() }
        CGPDFOperatorTableSetCallback(table, "Tj") { scanner, info in
            guard let string = Operands(scanner: scanner).string() else { return }
            interpreter(info)?.showText(string)
        }
        CGPDFOperatorTableSetCallback(table, "'") { scanner, info in
            guard let string = Operands(scanner: scanner).string(), let interpreter = interpreter(info) else { return }
            interpreter.nextTextLine()
            interpreter.showText(string)
        }
        CGPDFOperatorTableSetCallback(table, "\"") { scanner, info in
            let operands = Operands(scanner: scanner)
            guard let string = operands.string(), let spacing = operands.numbers(2), let interpreter = interpreter(info) else { return }
            interpreter.state.text.wordSpacing = spacing[0]
            interpreter.state.text.characterSpacing = spacing[1]
            interpreter.nextTextLine()
            interpreter.showText(string)
        }
        CGPDFOperatorTableSetCallback(table, "TJ") { scanner, info in
            guard let array = Operands(scanner: scanner).array(), let interpreter = interpreter(info) else { return }
            for index in 0..<array.count {
                if let string = array.string(at: index) {
                    interpreter.showText(string)
                } else if let adjustment = array.number(at: index) {
                    interpreter.adjustText(by: adjustment)
                }
            }
        }
    }
}
