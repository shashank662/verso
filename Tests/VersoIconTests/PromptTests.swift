import SwiftUI
import Testing
@testable import VersoUI

@Suite("Prompts") struct PromptTests {
    @Test @MainActor func wholeExamples() throws {
        for people in [false, true] {
            let words = TasksView.prompts(people: people)
            let field = Field(words[0], shorter: Array(words.dropFirst()), text: .constant(""))
            let font = Font.system(size: 14.5)
            let widths = try words.map { try #require(ImageRenderer(content: Text($0).font(font)).cgImage).width }
            for width in [100, 220, 255, 315, 440] {
                let drawing = ImageRenderer(content: field.hint.font(font))
                drawing.proposedSize = ProposedViewSize(width: CGFloat(width), height: nil)
                let actual = try #require(drawing.cgImage).width
                #expect(actual == widths.first { $0 <= width })
            }
        }
    }
}
