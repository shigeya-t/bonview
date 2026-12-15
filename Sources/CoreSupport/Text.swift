// String helpers the core needs from Foundation's NSString API, which Android's
// FoundationEssentials does not have.

extension StringProtocol {
    /// Like `trimmingCharacters(in: .whitespaces)`: drops leading and trailing Unicode
    /// space separators (Zs, which includes U+3000), tabs and U+200B, not newlines.
    public func trimmingWhitespace() -> String {
        let scalars = unicodeScalars
        guard let first = scalars.firstIndex(where: { !$0.isHorizontalWhitespace }) else { return "" }
        let last = scalars.lastIndex(where: { !$0.isHorizontalWhitespace })!
        var out = String.UnicodeScalarView()
        out.append(contentsOf: scalars[first...last])
        return String(out)
    }
}

extension Unicode.Scalar {
    /// Apple's CharacterSet.whitespaces: general category Zs, U+0009 and U+200B (ZERO WIDTH SPACE,
    /// Zs in old Unicode versions) — the same set for every scalar.
    var isHorizontalWhitespace: Bool {
        self == "\t" || self == "\u{200B}" || properties.generalCategory == .spaceSeparator
    }
}

extension BinaryInteger {
    /// Upper-case hexadecimal, zero-padded to `digits` (like `String(format: "%02X")`).
    public func hex(_ digits: Int) -> String {
        let s = String(self, radix: 16, uppercase: true)
        return s.count >= digits ? s : String(repeating: "0", count: digits - s.count) + s
    }
}
