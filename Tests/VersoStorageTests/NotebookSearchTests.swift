import Foundation
import Testing
@testable import VersoCore

@MainActor final class NotebookSearchTests: HomeTest {
    @Test func previewsUseTheSavedKindForClipsAndBlocks() async throws {
        let store = try openStore(), clips = try await Clips(home: home)
        let book = try store.addBook("Example")
        let text = try store.addBlock(to: nil, body: "example")
        let code = try store.addBlock(to: nil, kind: .code, body: "example")
        let clip = try await clips.add(kind: .code, text: "example")
        let hits = try await store.searchNotebook("example", clips: clips).hits
        #expect(Set(hits.filter(\.isCode).map(\.id)) == [.item(.block(code)), .clip(clip.id)])
        #expect(Set(hits.filter { !$0.isCode }.map(\.id)) == [.item(.block(text)), .item(.book(book))])
    }

    @Test func codeTitlesAndWordsFromPictures() async throws {
        let store = try openStore(), clips = try await Clips(home: home)
        let book = try store.addBook("Cookbook"), chapter = try store.addChapter("Recipes", to: book)
        let page = try store.addPage("Servers", to: chapter)
        let block = try store.addBlock(to: page, kind: .code, body: "deployment/quiz userName user_id kubectl-foo api.example.com", language: "Shell")
        for text in ["deploy qui", "name", "userName", "user id", "kub foo", "api example com", "shell"] {
            #expect(try await store.searchNotebook(text, clips: clips).hits.map(\.id) == [.item(.block(block))])
        }
        #expect(try await store.searchNotebook("cook").hits.first?.id == .item(.book(book)))
        #expect(try await store.searchNotebook("recipes").hits.first?.id == .item(.chapter(chapter)))
        #expect(try await store.searchNotebook("servers").hits.first?.id == .item(.page(page)))
        try store.rename(.page(page), to: "Mixing")
        #expect(try await store.searchNotebook("servers").hits.isEmpty)
        try store.delete(.book(book))
        #expect(try await store.searchNotebook("deployment").hits.isEmpty)
        try store.restore(.book(book))
        #expect(try await store.searchNotebook("deployment").hits.count == 1)
        let image = try await clips.add(kind: .image, picture: Data([1, 3, 5]))
        try await clips.setWords("streetAddress", for: image.id)
        #expect(try await store.searchNotebook("address", clips: clips).hits.first?.id == .clip(image.id))
        try await clips.setWords("blueberries", for: image.id)
        #expect(try await store.searchNotebook("address", clips: clips).hits.isEmpty)
        #expect(try await store.searchNotebook("blueberries").hits.isEmpty)
        let pin = try await store.pin(image, from: clips)
        #expect(try await store.searchNotebook("blueberries", clips: clips).hits.map(\.id) == [.item(.block(pin))])
        #expect(try await store.searchNotebook("\" * ---", clips: clips).hits.isEmpty)
    }

    @Test func correctsOnlyUnknownPrefixesAcrossBothIndexes() async throws {
        let store = try openStore(), clips = try await Clips(home: home)
        let pin = try store.addBlock(to: nil, body: "deployment testing quiz café 1234")
        for word in ["deplyoment", "deploment", "deploxment", "deplxyment", "deploxmenz", "deplyo", "dployment", "deplooyment"] {
            let results = try await store.searchNotebook(word, clips: clips)
            #expect(results.hits.first?.id == .item(.block(pin)), "\(word)")
            #expect(results.corrections[word] == ["deployment"], "\(word)")
        }
        for word in ["quzi", "quix", "quizz", "quz"] {
            #expect(try await store.searchNotebook(word).corrections[word] == ["quiz"])
        }
        for word in ["qxxz", "qi", "12", "1235", "cafe", "deplo", "qui"] {
            #expect(try await store.searchNotebook(word).corrections.isEmpty)
        }
        let clip = try await clips.add(text: "quixotic")
        let exact = try await store.searchNotebook("quix", clips: clips)
        #expect(exact.hits.map(\.id) == [.clip(clip.id)] && exact.corrections.isEmpty)
        let none = try await store.searchNotebook("quix deployment", clips: clips)
        #expect(none.hits.isEmpty && none.corrections.isEmpty)
        try await clips.clear()
        #expect(try await store.searchNotebook("quix deployment", clips: clips).hits.map(\.id) == [.item(.block(pin))])
    }

    @Test func commonAlternativesFirstAndPinsBeforeScoreThenDate() async throws {
        let store = try openStore(), clips = try await Clips(home: home)
        let page = try store.addPage("P", to: store.addChapter("C", to: store.addBook("B")))
        let first = try store.addBlock(to: page, body: "cold", now: thisSecond)
        let second = try store.addBlock(to: page, body: "cold", now: thisSecond + 1)
        let longer = try store.addBlock(to: page, body: "cold winters in the north", now: thisSecond + 2)
        let pin = try store.addBlock(to: nil, body: "cold and hardly ever sunny here", now: thisSecond - 10)
        let clip = try await clips.add(text: "cord")
        let result = try await store.searchNotebook("coxd", clips: clips)
        #expect(result.corrections["coxd"] == ["cold", "cord"])
        #expect(result.hits.first?.id == .item(.block(pin)))
        #expect(result.hits.contains { $0.id == .clip(clip.id) })
        #expect(try await store.searchNotebook("cold").hits.map(\.id) == [pin, second, first, longer].map { .item(.block($0)) })
        #expect(try await store.searchNotebook("cold", limit: 1).hits.first?.pinned == true)
    }

    @Test func oneCorrectionAcrossBooksCopiesCurrentItemsAndHistory() async throws {
        let store = try openStore(), clips = try await Clips(home: home)
        let live = try #require(store.addIdea("deployment guide"))
        let done = try #require(store.addIdea("deployment notes"))
        #expect(store.finishIdea(done))
        let pin = try store.addBlock(to: nil, body: "deployment script")
        let clip = try await clips.add(text: "deployment command")
        let text = "deplyoment"
        let result = try await store.searchNotebook(text, clips: clips, searchEverything: true)
        let changes = result.corrections
        #expect(changes == [text: ["deployment"]])
        #expect(Set(result.hits.map(\.id)) == [.item(.block(pin)), .clip(clip.id)])
        #expect(store.search(text, corrections: changes)?.ideas.contains(live) == true)
        #expect(store.history(search: text, corrections: changes).map(\.itemID) == [done])
        #expect(store.historyCount(search: text, corrections: changes) == 1)
        #expect(store.search(text, corrections: [:])?.ideas.isEmpty == true)
        #expect(store.history(search: text, corrections: [:]).isEmpty)
        #expect(store.historyCount(search: text, corrections: [:]) == 0)
        let exact = try #require(store.addIdea("deplyoment as typed"))
        let unchanged = try await store.searchNotebook(text, clips: clips, searchEverything: true)
        #expect(unchanged.corrections.isEmpty && unchanged.hits.isEmpty)
        #expect(store.search(text, corrections: unchanged.corrections)?.ideas == [exact])
        #expect(try await store.searchNotebook(text, clips: clips).hits.count == 2)
    }

    @Test func existingSearchAndHistoryShareTheCorrection() throws {
        let store = try openStore()
        let idea = try #require(store.addIdea("deployment timer")), other = try #require(store.addIdea("timekeeper"))
        #expect(store.search("deplyoment tim")?.ideas == [idea])
        #expect(store.search("tim")?.ideas == [idea, other])
        #expect(store.search("deplyoment")?.corrections == ["deplyoment": ["deployment"]])
        #expect(store.finishIdea(idea))
        #expect(store.history(search: "deplyoment").map(\.itemID) == [idea])
        #expect(store.historyCount(search: "deplyoment") == 1)
        #expect(store.corrections(for: "deplyoment") == ["deplyoment": ["deployment"]])
        store.set("tasks.people", "1")
        let project = try #require(store.projects.first?.id)
        let issue = try #require(store.addIssue(title: "deployment", project: project, person: "Timer"))
        #expect(store.search("ME-1 timer deplyoment")?.issues == [issue])
    }
}
