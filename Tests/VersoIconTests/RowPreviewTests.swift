import Testing
@testable import VersoUI

@Suite("Text in rows")
struct RowPreviewTests {
    @Test func shortTextStaysWholeAndALongTailIsLeftForOpening() {
        let first = String(repeating: "字", count: 1_500)
        #expect(first.rowPreview == first)
        #expect((first + "more").rowPreview == first + "…")
        let marks = "a" + String(repeating: "\u{301}", count: 100_000)
        #expect(marks.rowPreview.unicodeScalars.count == 1_501)
    }
}
