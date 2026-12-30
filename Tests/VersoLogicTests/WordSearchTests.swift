import Testing
@testable import VersoCore

@Suite("Finding things by everyday words")
struct WordSearchTests {
    private let search = WordSearch([
        ["Light or dark", "night mode appearance", "Theme", "Follow macOS"],
        ["Sound", "noise quiet mute", "Alerts and reminders", ""],
        ["Clear unpinned copies", "delete history", "Notebook", "Pins and books stay"],
        ["Size", "bigger smaller", "Icon", "The café is not on the résumé"],
    ])
    private func places(_ text: String) -> [Int] { (search.find(text) ?? [:]).keys.sorted() }
    /// The best one first.
    private func order(_ text: String, in things: [[String]]) -> [Int] {
        (WordSearch(things).find(text) ?? [:]).sorted { ($0.value, $0.key) < ($1.value, $1.key) }.map(\.key)
    }

    @Test func findsTitlesWordsSectionsAndNotes() {
        #expect(places("sound") == [1])
        #expect(places("quiet") == [1])
        #expect(places("notebook") == [2])
        #expect(places("stay") == [2])
    }

    @Test func theBeginningOfAWordIsEnoughAndTheMiddleIsNot() {
        #expect(places("appear") == [0])
        #expect(places("pinned").isEmpty)
    }

    @Test func everyWordHasToFitButNotInOnePlace() {
        #expect(places("dark mode") == [0])
        #expect(places("theme night") == [0])
        #expect(places("dark noise").isEmpty)
    }

    @Test func caseAccentsAndSignsDoNotMatter() {
        #expect(places("CAFE") == [3])
        #expect(places("  “Résumé”, ") == [3])
        #expect(places("dark-mode!") == [0])
    }

    @Test func smallMistakesInLongerWordsAreForgiven() {
        #expect(places("smalelr") == [3], "two letters changed places")
        #expect(places("uiet").isEmpty, "a short word has to be right")
        #expect(places("appaerence") == [0], "two mistakes in a long word")
        #expect(places("histroy") == [2])
        #expect(places("zzzzzzzz").isEmpty)
    }

    @Test func whatIsSpelledRightIsNoMistake() {
        // One letter from “noises” too, but there is a “noisy”.
        #expect(order("noisy", in: [["Noises"], ["Noisy"]]) == [1])
    }

    @Test func wordsInPassingOnlyCountAlone() {
        #expect(places("how do I turn off the sound") == [1])
        #expect(places("make it bigger") == [3])
        #expect(places("or") == [0], "it is all that was typed")
    }

    @Test func whatToDoWithItIsSaidInPassing() {
        for text in ["disable sound", "stop the sound", "don’t show sound", "don't hide sound", "enable sound"] { #expect(places(text) == [1], "\(text)") }
    }

    @Test func oneOrManyIsTheSame() {
        let things = [["Holiday"], ["Holidays"], ["Watches"], ["Watch"], ["Copy"], ["Copies"], ["Access"], ["Status"]]
        for text in ["holiday", "holidays"] { #expect(order(text, in: things) == [0, 1]) }
        for text in ["watch", "watches"] { #expect(order(text, in: things) == [2, 3]) }
        for text in ["copy", "copies"] { #expect(order(text, in: things) == [4, 5]) }
        #expect(order("access", in: things) == [6])
        #expect(order("status", in: things) == [7])
    }

    @Test func aMistakeIsNeverInTheFirstLetter() {
        #expect(order("notion", in: [["motion"]]).isEmpty)
        #expect(order("slack", in: [["black"]]).isEmpty)
        #expect(order("moiton", in: [["motion"]]) == [0])
    }

    @Test func theBestComesFirst() {
        let things = [["Movement", "size"], ["Text", "", "Size"], ["Sizeable"], ["Size"]]
        #expect(order("size", in: things) == [3, 2, 0, 1])
        #expect(order("text size", in: things) == [1])
    }

    @Test func nothingTypedIsNotTheSameAsNothingFound() {
        #expect(search.find("") == nil)
        #expect(search.find(" ⌘ … ") == nil)
        #expect(search.find("xylophone") == [:])
    }

    @Test func aPastedPageIsCutShort() {
        #expect(WordSearch.words(String(repeating: "word ", count: 50_000)).count == 12)
        #expect(places(String(repeating: "x", count: 500_000)).isEmpty)
    }
}
