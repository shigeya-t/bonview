import Foundation
import Testing
@testable import TSCore

struct JISX0208Tests {
    @Test func tableHas94By94Cells() {
        #expect(ARIBString.jisX0208Rows.count == 94)
        #expect(ARIBString.jisX0208Rows.allSatisfy { $0.unicodeScalars.count == 94 })
        #expect(ARIBString.jisX0208Table.count == 94 * 94)
    }

    @Test func knownCells() {
        #expect(ARIBString.jisX0208(0x30, 0x21) == "亜")
        #expect(ARIBString.jisX0208(0x24, 0x22) == "あ")
        #expect(ARIBString.jisX0208(0x21, 0x21) == "\u{3000}")
        #expect(ARIBString.jisX0208(0x74, 0x26) == "熙")
        // Unassigned cell, and bytes outside 0x21…0x7E.
        #expect(ARIBString.jisX0208(0x22, 0x2F) == nil)
        #expect(ARIBString.jisX0208(0x20, 0x21) == nil)
        #expect(ARIBString.jisX0208(0x21, 0x7F) == nil)
    }

    #if canImport(Darwin)
    /// The generated table is what Apple's EUC-JP converter (used before) gives for every cell.
    @Test func matchesTheEUCJPConverter() {
        for c1 in UInt8(0x21)...0x7E {
            for c2 in UInt8(0x21)...0x7E {
                var expected = String(bytes: [c1 | 0x80, c2 | 0x80], encoding: .japaneseEUC)
                if expected == "\u{FFFD}" { expected = nil }
                #expect(ARIBString.jisX0208(c1, c2) == expected, "\(c1) \(c2)")
            }
        }
    }
    #endif
}
