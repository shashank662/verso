import AppKit
import Carbon.HIToolbox
import Testing
@testable import VersoCore
@testable import VersoUI

@MainActor
final class NotebookDeskTests {
    private let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "notebook-\(UUID())", directoryHint: .isDirectory))
    private let board = NSPasteboard(name: .init("verso-test-\(UUID())"))
    private let model: AppModel, store: Store, desk: NotebookDesk

    private struct NoPhone: PhoneLine {
        func send(_ message: PhoneMessage, with access: PhoneAccess) async -> PhoneOutcome {
            Testing.Issue.record("A copy must stay on the Mac")
            return .delivered
        }
    }

    init() async throws {
        store = try Store(home: home)
        let prefs = Preferences(store: store), secrets = MemorySecrets()
        let engine = WatchEngine(store: store, checker: Checker(wispr: home.root, mail: NoMail()), secrets: secrets)
        model = AppModel(store: store, engine: engine, prefs: prefs, voice: VoiceDesk(store: store, prefs: prefs),
                         ask: AskDesk(store: store, prefs: prefs, line: DeadLine()),
                         phone: PhoneDesk(line: NoPhone(), secrets: secrets, saved: store.setting, save: store.set), board: board)
        desk = model.notebook
        desk.origin = { ("Writer", "test.writer") }
        desk.permission = { .alwaysAllow }
        desk.start()
        await desk.ready()
    }

    isolated deinit {
        desk.stop()
        board.releaseGlobally()
        try? FileManager.default.removeItem(at: home.root)
    }

    @Test func previewsJoinShellContinuationsButKeepLiteralBackslashes() {
        #expect("kubectl \\\n  get \\\r\npods\\\r-n staging".oneLine == "kubectl get pods -n staging")
        #expect("one\\two\nthree\\".oneLine == "one\\two three\\")
    }

    @Test func featureMigrationAndDrafts() throws {
        #expect(model.prefs.disabled.isEmpty)
        #expect(Feature.allCases.count == 8 && Set(Feature.allCases.map(\.symbol)).count == 8)
        store.set("panel.hidden", #"["ideas","tasks","reminders","notebook","watch","done","calendar","alien"]"#)
        store.set("calendar.page", "0")
        store.set("ask.on", "0")
        let migrated = Preferences(store: store)
        #expect(migrated.disabled == [.ideas, .tasks, .done, .ask])
        #expect(migrated.setFeature(.tasks, on: true))
        #expect(Preferences(store: store).disabled == [.ideas, .done, .ask])
        model.ideaDraft = "Still here"
        model.captureDraft = "Only an idea"
        model.choose(.ideas, on: false)
        #expect(model.confirming == .ideas && model.tabs.contains(.ideas))
        model.setFeature(.ideas, on: false)
        #expect(store.setting("drafts")?.contains("Still here") == true)
        #expect(!model.captureKinds.contains(.idea) && !model.uses(.voice))
        model.prepareCapture(.task)
        #expect(model.captureDraft.isEmpty && model.captureKind == .task)
        #expect(model.saveDrafts() && store.setting("drafts")?.contains("Only an idea") == true)
        var offered: [Feature] = []
        model.actions.savedWhileOff = { offered.append($0) }
        #expect(model.addIdea("Dropped"))
        #expect(offered == [.ideas] && model.count(of: .ideas) == 0)
        model.setFeature(.ideas, on: true)
        model.prepareCapture(.task)
        #expect(model.captureDraft == "Only an idea" && model.captureKind == .idea)
        #expect(model.ideaDraft == "Still here" && model.count(of: .ideas) == 1 && model.uses(.voice))
        try store.db.execute("CREATE TRIGGER full BEFORE INSERT ON settings BEGIN SELECT RAISE(ABORT,'full'); END")
        model.setFeature(.ideas, on: false)
        #expect(model.tabs.contains(.ideas) && store.problem != nil)
    }

    @Test func parkingTwiceKeepsBothCaptures() {
        model.captureDraft = "First"
        model.setFeature(.ideas, on: false)
        model.prepareCapture(.task)
        model.captureDraft = "Second"
        model.setFeature(.ideas, on: true)
        model.captureKind = .idea
        model.setFeature(.ideas, on: false)
        model.prepareCapture(.task)
        #expect(model.captureDraft.isEmpty && model.saveDrafts())
        let saved = store.setting("drafts") ?? ""
        #expect(saved.contains("First") && saved.contains("Second"))
        model.setFeature(.ideas, on: true)
        model.prepareCapture(.idea)
        #expect(model.captureDraft.contains("First") && model.captureDraft.contains("Second"))
    }

    @Test func aClosedWatchEditorHasNoDraft() {
        model.edit(WatchDraft(kind: .price))
        model.editingWatch?.name = "Price"
        #expect(model.hasWatchDraft)
        model.editingWatch = nil
        #expect(!model.hasWatchDraft && model.consequence(.watch) == nil)
    }

    @Test func tabOrderAndVisibility() {
        model.prefs.tabs = ["done", "watch", "ideas", "tasks", "watch"]
        #expect(model.tabs.prefix(3) == [.done, .watch, .notebook])
        #expect(model.count(of: .notebook) == 0)
        for tab in model.tabs.dropFirst() { model.setFeature(tab, on: false) }
        model.setFeature(.done, on: false)
        #expect(model.tabs == [.done])
        model.show(.notebook)
        #expect(model.tab == .done && model.tabs == [.done])
        model.setFeature(.notebook, on: true)
        #expect(model.tabs == [.done, .notebook])
        #expect(Preferences(store: store).disabled == model.prefs.disabled)
    }

    @Test func hiddenTabKeepsItsSlotWhenOthersMove() {
        model.prefs.tabs = ["ideas", "notebook", "tasks", "watch"]
        model.setFeature(.notebook, on: false)
        var order = model.tabs
        order.swapAt(0, 1)
        model.arrange(order)
        model.setFeature(.notebook, on: true)
        #expect(model.tabs.prefix(3) == [.tasks, .notebook, .ideas])
    }

    @Test func navigateAwayFromAPictureOrFiling() throws {
        let page = try desk.newPage(in: nil, book: nil)
        desk.preview = .clip(1)
        desk.destination = .clip(2)
        try desk.open(.page(page))
        #expect(desk.preview == nil && desk.destination == nil)
        desk.destination = .clip(3)
        model.show(.ideas)
        #expect(desk.destination == nil)
        model.show(.notebook)
        desk.preview = .clip(4)
        model.isSearching = true
        #expect(desk.preview == nil)
    }

    @Test func optionsAndPauseSurviveRestart() async throws {
        #expect(!desk.options.enabled && desk.options.readsPictures && desk.options.limits == Clips.Limits())
        #expect(desk.watch.timer == nil && desk.options.ids.isEmpty && desk.options.keepsPhoneCopies)
        desk.change { $0.enabled = true; $0.days = 0; $0.count = 50; $0.readsPictures = false }
        desk.exclude("Test.Writer", name: "Writer")
        let now = Date.now
        desk.pause(now: now)
        #expect(desk.watch.state == .paused(until: now + 3600))
        let again = NotebookDesk(store, board: board)
        again.permission = { .alwaysAllow }
        again.start()
        await again.ready()
        defer { again.stop() }
        #expect(again.options == desk.options && again.watch.state == desk.watch.state && again.watch.timer == nil)
        again.resume()
        #expect(again.watch.state == .watching && again.options.limits == Clips.Limits(days: nil, count: 50))
    }

    @Test func stopEvenIfTheSettingCannotBeSavedYet() throws {
        desk.change { $0.enabled = true }
        try store.db.execute("PRAGMA query_only = ON")
        desk.pause()
        #expect(desk.watch.timer == nil && store.problem != nil)
        desk.change { $0.enabled = false }
        #expect(!desk.options.enabled && desk.watch.state == .off)
        try store.db.execute("PRAGMA query_only = OFF")
        model.flush()
        #expect(!NotebookDesk(store, board: board).options.enabled)
    }

    @Test func keysAreKeptLikeAnyOtherCopy() async throws {
        let text = "example ghp_" + String(repeating: "X", count: 36)
        desk.change { $0.enabled = true }
        board.clearContents()
        board.setString(text, forType: .string)
        desk.watch.poll()
        await desk.watch.pending?.value
        await desk.saving?.value
        let clips = try #require(desk.clips)
        #expect(try await clips.list().map(\.text) == [text])
        #expect(try await store.searchNotebook("example", clips: clips).hits.count == 1)
        let pin = try store.addBlock(to: nil, body: text)
        #expect(try store.block(pin)?.body == text)
    }

    @Test func keepingCopiesAndExclusions() async throws {
        let clips = try #require(desk.clips)
        desk.change { $0.enabled = true }
        desk.exclude("test.writer", name: "Writer")
        board.clearContents()
        board.setString("hidden", forType: .string)
        desk.watch.poll()
        await desk.watch.pending?.value
        await desk.saving?.value
        #expect(try await clips.list().isEmpty)
        desk.change { $0.excluded["test.writer"] = nil }
        board.clearContents()
        board.setString("kubectl rollout restart deploy/web", forType: .string)
        desk.watch.poll()
        await desk.watch.pending?.value
        await desk.saving?.value
        let copy = try #require(try await clips.list().first)
        #expect(copy.language == "shell" && copy.app == "Writer")
        try await clips.setLanguage(.swift, for: copy.id)
        #expect(try await store.searchNotebook("swift", clips: clips).hits.first?.id == .clip(copy.id))
        try await clips.setLanguage(nil, for: copy.id)
        #expect(try await clips.clip(copy.id)?.kind == .text)
        model.copy("own text")
        await desk.putting?.value
        desk.watch.poll()
        await desk.watch.pending?.value
        await desk.saving?.value
        #expect(try await clips.list().map(\.text) == ["own text", copy.text], "what Verso copies is a copy like any other")
        #expect(try await clips.list().first?.app == "Verso" && board.string(forType: .string) == "own text")
        desk.present = { false }
        model.copy("hidden on lock")
        #expect(board.string(forType: .string) == "own text")
    }

    @Test func openOnlyWebLinksAndOnlyWhenHere() async throws {
        let clips = try #require(desk.clips)
        let url = "https://example.org/" + String(repeating: "a", count: 240)
        let good = try await clips.add(kind: .link, text: url)
        let bad = try await clips.add(text: "file:///private/tmp/example")
        var opened: URL?
        model.browse = { opened = $0 }
        await #expect(throws: CheckProblem.self) { try await self.desk.openLink(.clip(bad.id)) }
        #expect(opened == nil)
        try await desk.openLink(.clip(good.id))
        #expect(opened?.absoluteString == url)
        desk.present = { false }
        try await desk.copy(.clip(good.id))
        #expect(board.string(forType: .string) == nil)
    }

    @Test func pruneOnChangeAndOnTheNextHour() async throws {
        let clips = try #require(desk.clips)
        let now = Date.now
        try await clips.add(text: "yesterday", now: now - 86401)
        desk.change { $0.days = 1 }
        await desk.pruning?.value
        #expect(try await clips.list().isEmpty)
        try await clips.add(text: "still here", now: now)
        desk.prune(now: now + 86401)
        await desk.pruning?.value
        #expect(try await clips.list().isEmpty)
    }

    @Test func aChangedPageSurvivesFailedFiling() throws {
        let id = try desk.newPage(in: nil, book: nil)
        let original = try #require(try store.page(id))
        try store.setPagePinned(id, true)
        try desk.discardUnusedPage(original)
        #expect(try store.page(id)?.pinned == true)
        try store.setPagePinned(id, false)
        try store.rename(.page(id), to: "Changed", now: original.updatedAt)
        try desk.discardUnusedPage(original)
        #expect(try store.page(id)?.title == "Changed")
        try store.rename(.page(id), to: original.title, now: original.updatedAt + 1)
        try desk.discardUnusedPage(original)
        #expect(try store.page(id) != nil)
        let block = try store.addBlock(to: id, body: "keep", now: original.updatedAt)
        try desk.discardUnusedPage(original)
        #expect(try store.block(block)?.body == "keep")
    }

    @Test func quitMustAskWhenATitleCannotBeSaved() throws {
        let page = try desk.newPage(in: nil, book: nil)
        let title = String(repeating: "x", count: 4097)
        desk.stage(title, for: .page(page))
        model.flush()
        #expect(desk.hasUnsavedEdit && model.unsaved[NotebookItem.page(page).key]?.text == title)
        desk.stage("Short", for: .page(page))
        model.flush()
        #expect(!desk.hasUnsavedEdit)
    }

    @Test func failedFilingLeavesNoEmptyPageOrEditor() async throws {
        let clips = try #require(desk.clips)
        let copy = try await clips.add(text: "File me")
        let book = try store.addBook("Guide")
        let chapter = try store.addChapter("Notes", to: book)
        try desk.open(.chapter(chapter))
        desk.destination = .clip(copy.id)
        try await clips.delete(copy.id)
        await #expect(throws: CheckProblem.self) { try await self.desk.fileOnNewPage(.clip(copy.id)) }
        #expect(try store.pages(of: chapter).isEmpty)
        #expect(desk.destination == .clip(copy.id) && desk.editing == nil)
        let next = try await clips.add(text: "Try again")
        desk.destination = .clip(next.id)
        try await desk.fileOnNewPage(.clip(next.id))
        let page = try #require(desk.pageID)
        #expect(try store.blocks(of: page).first?.body == next.text)
        #expect(desk.destination == nil && desk.editing == .page(page))
    }

    @Test func onlyLoosePinsCanBeDeletedFromTheClipboard() throws {
        let page = try desk.newPage(in: nil, book: nil)
        try store.setPagePinned(page, true)
        let loose = try store.addBlock(to: nil, body: "Loose")
        try store.addBlock(to: page, body: "Filed", pinned: true)
        let pins = try store.pins()
        #expect(pins.count == 3 && pins.filter { !$0.inBook }.map(\.id) == [.block(loose)])
    }

    @Test func undoAndFiling() async throws {
        let clips = try #require(desk.clips)
        let copy = try await clips.add(text: "a sentence")
        try await desk.removeCopy(copy.id)
        #expect(try await clips.list().isEmpty)
        let previous = clips.version
        model.undo()
        await desk.undoing?.value
        #expect(clips.version > previous)
        try await desk.file(.clip(copy.id), to: nil)
        let id = try #require(try store.pins().first?.id)
        #expect(try await clips.list().isEmpty)
        try await desk.file(.item(id), to: nil)
        let returned = try #require(try await clips.list().first)
        #expect(returned.text == copy.text)
        let page = try desk.newPage(in: nil, book: nil)
        try await desk.file(.clip(returned.id), to: page)
        try store.setPagePinned(page, true)
        try await clips.add(text: "gone")
        await desk.clear()
        #expect(try await clips.list().isEmpty)
        #expect(try store.blocks(of: page).first?.body == copy.text && store.pins().first?.id == .page(page))
        desk.remove(.page(page))
        #expect(try store.page(page) == nil)
        model.undo()
        #expect(try store.page(page)?.pinned == true)
    }

    @Test func sqlitePreviewAndLaterPartsReassembleTheOriginalScalars() async throws {
        let page = try desk.newPage(in: nil, book: nil)
        for cluster in ["e\u{301}", "👩‍👩‍👧‍👦", "\r\n"] {
            let pad = String(repeating: "x", count: NotebookText.size - 1)
            let original = pad + cluster + pad + cluster + "end"
            let id = try store.addBlock(to: page, body: original)
            let previews = try await Store.blockPreviews(in: home, page: page, limit: 10, through: nil)
            let preview = try #require(previews.first { $0.id == id })
            var joined = NotebookText(preview.body).part
            var full = NotebookText(original)
            #expect(joined == pad)
            while full.hasNext { full.next(); joined += full.part }
            #expect(joined.utf8.elementsEqual(original.utf8))
            full.previous()
            #expect(full.whole.utf8.elementsEqual(original.utf8))
        }
    }

    @Test func typingAtAPortionBoundaryKeepsKeystrokesInOrder() {
        let first = String(repeating: "a", count: NotebookText.size)
        var text = NotebookText(first + "rest")
        text.replace(text.part + "B")
        text.replace(text.part + "C")
        #expect(text.whole == first + "BCrest")
        text.replace(String(repeating: "x", count: Copied.textLimit))
        #expect(text.part.count == NotebookText.size && text.whole.hasSuffix("xrest"))
    }

    @Test func editingOnePartOfAMegabyteKeepsBothEnds() throws {
        let first = String(repeating: "x", count: NotebookText.size)
        let rest = String(repeating: "y", count: Copied.textLimit - first.utf8.count - 4)
        var text = NotebookText(first + "🌻" + rest)
        #expect(text.part == first && !text.hasPrevious && text.hasNext)
        text.next()
        #expect(text.part.first == "🌻" && text.part.count == NotebookText.size)
        text.replace("edited")
        text.previous()
        #expect(text.part == first && text.whole == first + "edited" + rest.dropFirst(NotebookText.size - 1))
        text.next()
        #expect(text.part.hasPrefix("edited") && text.part.count == NotebookText.size)
    }

    @Test func blankTitlesAndUnchangedEditsLeaveTheOriginalAlone() throws {
        let page = try desk.newPage(in: nil, book: nil)
        let block = try store.addBlock(to: page, body: "hello")
        let version = store.notebookVersion
        for title in ["New page", "   \n"] {
            desk.edit(.page(page))
            desk.stage(title, for: .page(page))
            #expect(desk.finishEditing())
        }
        desk.edit(.block(block))
        desk.stage("hello", for: .block(block))
        #expect(desk.finishEditing())
        #expect(try store.page(page)?.title == "New page" && store.notebookVersion == version)
        #expect(model.unsaved.isEmpty)
    }

    @Test func typingSurvivesAStorageFailure() throws {
        let page = try desk.newPage(in: nil, book: nil)
        desk.add(to: page, code: true)
        let id = try #require(try store.blocks(of: page).first?.id)
        let item = NotebookItem.block(id)
        desk.stage("   let count = 2\n", for: item)
        try store.db.execute("PRAGMA query_only = ON")
        model.flush()
        #expect(store.problem != nil && model.unsaved[item.key]?.text == "   let count = 2\n")
        #expect(!desk.finishEditing() && desk.editing == item && desk.hasUnsavedEdit)
        try store.db.execute("PRAGMA query_only = OFF")
        model.flush()
        #expect(!desk.hasUnsavedEdit)
        #expect(try store.block(id)?.body == "   let count = 2\n")
        desk.stage("cancel", for: item)
        desk.finishEditing(cancel: true)
        model.flush()
        desk.language(.swift, for: id)
        #expect(try store.block(id)?.body == "   let count = 2\n" && store.block(id)?.language == "swift")
    }

    @Test func keepTheSameCopyWhileTheClipboardChangesAndIgnoreALateAnswer() async throws {
        let clips = try #require(desk.clips), search = desk.search
        model.isOpen = true
        let first = try await clips.add(text: "word first", now: .now - 2)
        try await clips.add(text: "word second", now: .now - 1)
        try await clips.add(text: "word third")
        await search.find(desk.request("word"), in: desk)
        search.step(2)
        let chosen = try #require(search.hits.last?.id)
        #expect(chosen == .clip(first.id))
        try await clips.recopy(first.id)
        let refresh = try #require(desk.request("word"))
        await search.find(refresh, home: home) { text in
            #expect(search.shows(refresh) && search.hits.count == 3 && search.selected == 2)
            return try await store.searchNotebook(text, clips: clips)
        }
        #expect(search.selected == 0 && search.hits.first?.id == chosen)
        await search.find(desk.request("first"), home: home) { text in
            let late = try await store.searchNotebook(text, clips: clips)
            await search.find(desk.request("second"), in: desk)
            return late
        }
        #expect(search.shows(desk.request("second")) && search.hits.map(\.preview) == ["word second"])
    }

    @Test func reorderAcrossTheEndOfALoadedPortionAndDropOnEitherHalf() throws {
        let books = try (0..<4).map { try store.addBook("Book \($0)") }
        let chapters = try (0..<4).map { try store.addChapter("Chapter \($0)", to: books[0]) }
        let pages = try (0..<4).map { try store.addPage("Page \($0)", to: chapters[0]) }
        let blocks = try (0..<4).map { try store.addBlock(to: pages[0], body: "Block \($0)") }
        for rows in [books.map(NotebookItem.book), chapters.map(NotebookItem.chapter),
                     pages.map(NotebookItem.page), blocks.map(NotebookItem.block)] {
            desk.move(rows[1], down: true)
            #expect(try store.neighbour(of: rows[1], following: true) == rows[3])
            #expect(desk.drop(desk.beginDrag(rows[1]), on: rows[3], parent: nil, after: true))
            #expect(try store.neighbour(of: rows[3], following: true) == rows[1])
            #expect(desk.drop(desk.beginDrag(rows[1]), on: rows[0], parent: nil))
            #expect(try store.neighbour(of: rows[1], following: true) == rows[0])
            desk.move(rows[0], down: false)
            #expect(try store.neighbour(of: rows[0], following: false) == nil)
        }
    }

    @Test func reorderDragsDoNotOfferOrAcceptPlainText() {
        let provider = desk.dragProvider(.page(1))
        let external = NSItemProvider(object: "a note" as NSString)
        let type = NotebookDesk.dragType.identifier
        #expect(NotebookDesk.dragType.isDeclared, "or macOS never delivers it")
        #expect(provider.hasItemConformingToTypeIdentifier(type))
        #expect(!provider.hasItemConformingToTypeIdentifier("public.plain-text"))
        #expect(!external.hasItemConformingToTypeIdentifier(type))
    }

    @Test func movingAndFinding() async throws {
        let book = try store.addBook("Recipes"), chapter = try store.addChapter("Summer", to: book)
        let a = try store.addPage("Salad", to: chapter), b = try store.addPage("Juice", to: chapter)
        let other = try store.addChapter("Autumn", to: book)
        desk.move(.page(a), down: true)
        #expect(try store.pages(of: chapter).map(\.id) == [b, a])
        let token = desk.beginDrag(.page(b))
        #expect(!desk.drop("stranger", on: .chapter(other), parent: book))
        #expect(desk.drop(token, on: .chapter(other), parent: book))
        #expect(!desk.drop(token, on: .chapter(chapter), parent: book))
        #expect(try await Store.contents(in: home, book: book, offset: 0).compactMap(\.page?.id) == [a, b])
        #expect(try await Store.destinations(in: home, matching: "jui").map(\.id) == [b])
        #expect(try await Store.destinations(in: home, matching: "").count == 2)
        let block = try store.addBlock(to: b, body: "Strawberries and cream", pinned: true)
        model.isOpen = true
        let search = desk.search
        await search.find(desk.request("strawberires"), in: desk)
        let hit = try #require(search.hits.first)
        #expect(search.corrected == "strawberries" && search.location(hit) == "Recipes, Autumn")
        #expect(hit.id == .item(.block(block)))
        try desk.open(.block(block))
        #expect(desk.pageID == b && desk.chapterID == other && desk.bookID == book)
        #expect(!search.shows(desk.request("carrots")))
        await search.find(nil, in: desk)
        #expect(search.hits.isEmpty && search.completed == nil)
    }

    @Test func resumeUnreadPicturesAfterLowPowerAndFinishBlankOnes() async throws {
        let clips = try #require(desk.clips)
        let data = try encode([draw(12, 16)], as: "public.png")
        desk.words = PictureWords(lowPower: { true }, recognise: { _ in Testing.Issue.record("Read on low power"); return "" })
        desk.change { $0.enabled = true }
        desk.receive(try #require(Copied(picture: data)))
        await desk.saving?.value
        await desk.reading?.value
        let clip = try #require(try await clips.list().first)
        #expect(clip.needsWords)
        try await desk.file(.clip(clip.id), to: nil)
        await desk.reading?.value
        #expect(try store.unreadPictures().count == 1)
        let next = try await clips.add(kind: .image, picture: data, needsWords: true)
        let reopened = try await Clips(home: home)
        #expect(try await reopened.unreadPictures() == [next.id])
        desk.words = PictureWords(lowPower: { false }, recognise: { _ in "" })
        desk.readPictures()
        await desk.reading?.value
        #expect(try await clips.unreadPictures().isEmpty)
        #expect(try store.unreadPictures().isEmpty)
        desk.words = PictureWords(lowPower: { false }, recognise: { _ in Testing.Issue.record("Read twice"); return "" })
        desk.readPictures()
        await desk.reading?.value
    }

    @Test func clipboardCanStartOnDemandAfterACarefulLaunch() async throws {
        let other = NotebookDesk(store, board: board)
        other.permission = { .alwaysAllow }
        defer { other.stop() }
        other.change { $0.enabled = true }
        await other.ready()
        #expect(other.clips != nil && other.watch.state == .watching)
    }

    @Test func ordinaryCopiesCanTravelAndNotebookCopiesStayHere() async throws {
        var flags: [NSPasteboard.ContentsOptions] = []
        desk.watch.prepare = { [board] options in flags.append(options); board.prepareForNewContents(with: options) }
        model.copy("Ask answer")
        await desk.putting?.value
        #expect(board.types?.contains(PasteReader.marker) == false && board.string(forType: PasteReader.source) == PasteReader.own)
        let id = try store.addBlock(to: nil, body: "pin")
        try await desk.copy(.item(.block(id)))
        #expect(board.types?.contains(PasteReader.marker) == true, "a pin is in the list already")
        #expect(flags == [[], .currentHostOnly])
    }

    @Test func pastePictureReadsTheFileAndWatchingOnlyKeepsItsName() async throws {
        let url = home.root.appending(path: "view.png")
        let real = try encode([draw(120, 40)], as: "public.png")
        try real.write(to: url)
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        item.setData(try encode([draw(16, 16)], as: "public.png"), forType: .png)
        desk.change { $0.enabled = true }
        board.clearContents()
        board.writeObjects([item])
        desk.watch.poll()
        await desk.watch.pending?.value
        await desk.saving?.value
        #expect(try await desk.clips?.list().first?.text == "view.png")
        #expect(await desk.watch.picture(excluding: [])?.picture == real)
        try FileManager.default.removeItem(at: url)
        #expect(await desk.watch.picture(excluding: []) == nil)
    }

    @Test func picturesAndPrivatePaste() async throws {
        let data = try encode([draw(120, 40)], as: "public.png")
        let item = NSPasteboardItem()
        item.setData(data, forType: .png)
        item.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        board.clearContents()
        board.writeObjects([item])
        #expect(await desk.watch.picture(excluding: [])?.picture == data, "a picture marked as private is a picture too")
        let url = home.root.appending(path: "a.png")
        try data.write(to: url)
        #expect(await NotebookDesk.decode(url)?.width == 120)
        #expect(await NotebookPicture.thumbnail(data, 60)?.width == 60)
        let clips = try #require(desk.clips)
        desk.words = PictureWords(lowPower: { false }, recognise: { _ in "Visible words" })
        desk.change { $0.enabled = true }
        desk.receive(try #require(Copied(picture: data)))
        await desk.saving?.value
        await desk.reading?.value
        let row = try #require(try await clips.list().first)
        #expect(row.words == "Visible words")
        try await desk.copy(.clip(row.id))
        #expect(await desk.watch.picture(excluding: [])?.picture == data)
    }
}

extension NotebookDeskTests {
    @Test func plainAndFormattedWritesAndPinNames() async throws {
        let clips = try #require(desk.clips)
        desk.change { $0.enabled = true; $0.readsPictures = false }
        let item = NSPasteboardItem()
        let rtf = Data(#"{\rtf1\ansi \b word}"#.utf8), html = Data("<b>word</b>".utf8)
        item.setString("word", forType: .string)
        item.setData(rtf, forType: .rtf)
        item.setData(html, forType: .html)
        board.clearContents()
        board.writeObjects([item])
        desk.watch.poll()
        await desk.watch.pending?.value
        await desk.saving?.value
        let clip = try #require(try await clips.list().first)
        #expect(clip.formats == CopyFormats(rtf: rtf, html: html))
        _ = try await desk.write(.clip(clip.id), plain: true)
        #expect(board.string(forType: .string) == "word" && board.data(forType: .rtf) == nil && board.data(forType: .html) == nil)
        await desk.watch.pending?.value
        let latest = try #require(try await clips.clip(clip.id))
        let pin = try await store.pin(latest, from: clips)
        try store.namePin(pin, "Greeting")
        #expect(try store.pins().first?.menuTitle == "Greeting")
        try await desk.copy(.item(.block(pin)))
        #expect(board.string(forType: .string) == "word" && board.data(forType: .rtf) == rtf && board.data(forType: .html) == html)
    }

    @Test func plainTextLeavesOutMarkdownButKeepsTheLines() async throws {
        let clips = try #require(desk.clips)
        desk.change { $0.enabled = true; $0.readsPictures = false }
        let markdown = "**Who sees it**\n\n- Students who pay in `2027`\n- Everyone else", item = NSPasteboardItem()
        item.setString(markdown, forType: .string)
        item.setData(Data("<b>Who sees it</b><ul><li>Students</li></ul>".utf8), forType: .html)
        board.clearContents()
        board.writeObjects([item])
        desk.watch.poll()
        await desk.watch.pending?.value
        await desk.saving?.value
        let clip = try #require(try await clips.list().first)
        _ = try await desk.write(.clip(clip.id), plain: true)
        #expect(board.string(forType: .string) == "Who sees it\n\nStudents who pay in 2027\nEveryone else" && board.data(forType: .html) == nil)
        await desk.watch.pending?.value
        _ = try await desk.write(.clip(clip.id))
        #expect(board.string(forType: .string) == markdown && board.data(forType: .html) != nil, "a formatted paste is unchanged")
    }

    @Test func filesRoundTripAndMissingFilesAreReported() async throws {
        let clips = try #require(desk.clips)
        let files = ["orange.txt", "map.pdf"].map { home.root.appending(path: $0) }
        for url in files { try Data("never read".utf8).write(to: url) }
        let clip = try await clips.add(text: "orange.txt\nmap.pdf", formats: .init(files: files))
        let id = NotebookHit.ID.clip(clip.id)
        try await desk.copy(id)
        #expect(board.pasteboardItems?.compactMap { $0.string(forType: .fileURL) } == files.map(\.absoluteString))
        #expect(board.pasteboardItems?.allSatisfy { $0.types.contains(PasteReader.marker) } == true)
        try FileManager.default.removeItem(at: files[0])
        let result = try await desk.write(id)
        #expect(result.missing == 1 && board.pasteboardItems?.count == 1)
        try FileManager.default.removeItem(at: files[1])
        let count = board.changeCount
        await #expect(throws: CheckProblem.self) { try await self.desk.write(id) }
        #expect(count == board.changeCount)
    }

    @Test func oldOptionsAndShortcutsUpgradeAndRemovalSticks() {
        store.set("notebook.options", #"{"enabled":true,"readsPictures":false,"days":30,"count":500,"excluded":{"test.app":"Writer"}}"#)
        let other = NotebookDesk(store, board: board)
        #expect(other.options.enabled && other.options.days == 30 && other.options.ids.contains("test.app"))
        #expect(other.options.pasteRightAway && other.options.remote == nil && other.options.keepsPhoneCopies)
        store.set("shortcuts", "{}")
        let prefs = Preferences(store: store)
        #expect(prefs.shortcuts["clipboard"] == Shortcut.standard["clipboard"] && prefs.shortcuts["voice"] == nil)
        prefs.shortcuts["clipboard"] = nil
        #expect(Preferences(store: store).shortcuts["clipboard"] == nil)
    }
}

extension NotebookDeskTests {
    @Test func pickerSearchNavigationAndStaleAnswers() async throws {
        let clips = try #require(desk.clips), window = ClipWindow(desk, testing: true)
        desk.change { $0.enabled = true }
        defer { window.close() }
        let pin = try store.addBlock(to: nil, body: "Pinned")
        let book = try store.addBook("Travel"), chapter = try store.addChapter("Kitchen", to: book)
        let page = try store.addPage("Menus", to: chapter)
        let block = try store.addBlock(to: page, body: "rosemary")
        for i in 0..<20 { try await clips.add(text: "ordinary \(i)") }
        window.begin()
        await window.load()
        #expect(window.rows.first?.id == .item(.block(pin)) && window.selected == 1)
        for (code, index) in [(121, 15), (116, 1), (119, 20), (115, 0), (125, 1), (126, 0)] {
            #expect(window.key(code, "", []) && window.selected == index)
        }
        #expect(window.key(45, "n", .control) && window.selected == 1)
        #expect(window.key(35, "p", .control) && window.selected == 0)
        #expect(window.key(125, "", []))
        let selected = window.current?.id
        try await clips.add(text: "later")
        await window.load()
        #expect(window.current?.id == selected && window.selected == 2)
        window.query = "ordinary"
        let outdated = Task { await window.load() }
        await Task.yield()
        window.query = "rosemray"
        await window.load()
        await outdated.value
        #expect(window.current?.id == .item(.block(block)) && window.correction == "rosemary")
        #expect(window.key(16, "y", .command) && window.preview)
        window.query = "Pinned"
        await window.load()
        #expect(!window.preview && window.current?.id == .item(.block(pin)))
        #expect(window.key(53, "", []) && !window.open && window.rows.isEmpty)
    }

    @Test func onePastePerChoiceChecksTheBoardEvenWhileWaiting() async throws {
        let clips = try #require(desk.clips), window = ClipWindow(desk, testing: true)
        desk.change { $0.enabled = true }
        defer { window.close() }
        let format = CopyFormats(html: Data("<b>text</b>".utf8))
        try await clips.add(text: "text", formats: format)
        let app = PasteTarget(pid: 424242)
        var sends = 0, held = false, replace = false, switched = false
        let board = self.board
        window.paster = Paster(front: { switched ? nil : app }, secure: { false }, permitted: { true },
            modifiersHeld: { held }, wait: {
                held = false
                if replace { board.clearContents(); board.setString("other", forType: .string) }
            }, key: { 9 }, post: { [weak window] _, _ in
                #expect(window?.open == false && board.string(forType: .string) == "text")
                sends += 1
                return true
            })
        func pick(_ flags: NSEvent.ModifierFlags = []) async {
            window.begin()
            await window.load()
            #expect(window.key(18, "1", flags.union(.command)))
            window.choose(0, flags)
            await window.action?.value
            await desk.watch.pending?.value
        }
        await pick(.shift)
        #expect(sends == 1 && board.data(forType: .html) == nil)
        await pick(.option)
        #expect(sends == 1 && board.data(forType: .html) == format.html)
        desk.change { $0.copyOnly = true }
        await pick()
        #expect(sends == 1)
        desk.change { $0.copyOnly = false }
        held = true
        replace = true
        await pick()
        #expect(sends == 1 && board.string(forType: .string) == "other")
        window.begin()
        await window.load()
        switched = true
        window.choose(0, [])
        await window.action?.value
        #expect(sends == 1 && !window.open)
        switched = false
        window.begin()
        await window.load()
        window.choose(0, [])
        window.close()
        await window.action?.value
        #expect(sends == 1)
    }

    @Test func windowMovesAndRestoresOnlyTheSelectedCopy() async throws {
        let clips = try #require(desk.clips), window = ClipWindow(desk, testing: true)
        desk.change { $0.enabled = true }
        defer { window.close() }
        try await clips.add(text: "older")
        try await clips.add(text: "newest")
        window.begin()
        await window.load()
        func command(_ code: Int, _ text: String, _ mods: NSEvent.ModifierFlags) async {
            #expect(window.key(code, text, mods))
            await window.action?.value
            await window.load()
        }
        await command(35, "p", .option)
        #expect(window.rows.first?.pinned == true && window.selected == 0)
        #expect(window.current?.title == "newest")
        await command(35, "p", .command)
        #expect(try store.pins().isEmpty)
        #expect(window.current?.title == "newest")
        await command(51, "", .option)
        #expect(window.rows.map(\.title) == ["older"])
        await command(6, "z", .command)
        #expect(window.rows.map(\.title) == ["newest", "older"])
    }
}

extension NotebookDeskTests {
    @Test func morePinsAndVisibleNumbers() async throws {
        let window = ClipWindow(desk, testing: true)
        desk.change { $0.enabled = true }
        defer { window.close() }
        for i in 0..<102 { try store.addBlock(to: nil, body: "Pin \(i)") }
        window.begin()
        await window.load()
        #expect(window.rows.count == 100 && window.hasMorePins)
        window.morePins()
        #expect(window.rows.count == 102 && !window.hasMorePins && window.selected == 100)
        await window.load()
        #expect(window.rows.count == 102 && window.selected == 100)
        window.first = 90
        #expect(window.key(19, "2", [.command, .option]))
        await window.action?.value
        #expect(board.string(forType: .string) == "Pin 10")
    }
}

extension NotebookDeskTests {
    @Test func consecutiveDeletesFollowTheNeighbourAndUndoInReverse() async throws {
        let clips = try #require(desk.clips), window = ClipWindow(desk, testing: true)
        // The five seconds for bringing something back stand still. What happens after them has its own tests.
        let now = Date.now
        window.clock = { now }
        clips.waitForUndo = { try? await Task.sleep(for: .seconds(86400)) }
        desk.change { $0.enabled = true }
        defer { window.close() }
        for name in ["one", "two", "three", "four", "five"] { try await clips.add(text: name) }
        window.begin()
        await window.load()
        func press(_ code: Int, _ text: String = "") async {
            #expect(window.key(code, text, .command))
            await window.action?.value
            await window.load()
        }
        await press(125)
        await press(125)
        await press(51)
        #expect(window.current?.title == "two")
        await press(51)
        #expect(window.current?.title == "one")
        await press(51)
        #expect(window.current?.title == "four")
        for name in ["one", "two", "three"] {
            await press(6, "z")
            #expect(window.rows.contains { $0.title == name })
        }
        #expect(!window.key(6, "z", .command))
    }

    @Test func earlyKeysBelongOnlyToTheRequestedListAndUseTheLastModifiers() async throws {
        let clips = try #require(desk.clips), window = ClipWindow(desk, testing: true)
        desk.change { $0.enabled = true }
        defer { window.close() }
        let formats = CopyFormats(html: Data("<b>word</b>".utf8))
        try await clips.add(text: "word one", formats: formats)
        try await clips.add(text: "word two", formats: formats)
        try store.addBlock(to: nil, body: "pin")
        var sends = 0, secure = false
        window.paster = Paster(front: { PasteTarget(pid: 424242) }, secure: { secure }, permitted: { true },
            key: { 9 }, post: { _, _ in sends += 1; return true })
        window.begin()
        #expect(window.key(36, "", []))
        await window.load()
        await window.action?.value
        #expect(sends == 1 && board.string(forType: .string) == "word two")
        window.begin()
        window.first = 30
        window.query = "word"
        #expect(window.key(36, "", []))
        #expect(window.key(19, "2", [.command, .option, .shift]))
        await window.load()
        await window.action?.value
        #expect(sends == 1 && board.string(forType: .string) == "word one" && board.data(forType: .html) == nil)
        let count = board.changeCount
        window.begin()
        window.query = "word"
        #expect(window.key(36, "", []))
        window.query = "pin"
        await window.load()
        window.query = "word"
        await window.load()
        await window.action?.value
        #expect(window.open && count == board.changeCount)
        window.query = ""
        #expect(window.key(36, "", []))
        window.close()
        secure = true
        window.begin()
        secure = false
        await window.load()
        await window.action?.value
        #expect(window.open && count == board.changeCount)
        #expect(window.key(36, "", []))
        await window.action?.value
        #expect(board.changeCount != count && sends == 1)
    }

    @Test func pictureSpaceIsForTypingDuringSearch() async throws {
        let clips = try #require(desk.clips), window = ClipWindow(desk, testing: true)
        desk.change { $0.enabled = true }
        defer { window.close() }
        try await clips.add(kind: .image, picture: png(draw(12, 16)), words: "green notebook")
        window.begin()
        window.query = "green"
        await window.load()
        #expect(window.current?.kind == .image)
        #expect(!window.key(49, " ", []) && !window.preview)
        #expect(window.key(16, "y", .command) && window.preview)
    }

    @Test func recognisedWordsAreCheckedBeforeTruncatingForBothArchives() async throws {
        let clips = try #require(desk.clips), data = try png(draw(12, 16))
        await desk.reading?.value
        desk.change { $0.patterns = ["excluded"] }
        let clip = try await clips.add(kind: .image, picture: data, needsWords: true)
        let pin = try await store.addPicture(data, width: 12, height: 16, to: nil, needsWords: true)
        desk.words = PictureWords(lowPower: { false }, recognise: { _ in String(repeating: "a", count: 4100) + "excluded" })
        desk.readPictures()
        await desk.reading?.value
        #expect(try await clips.clip(clip.id)?.words == "")
        #expect(try store.block(pin)?.body == "")
        #expect(try await clips.unreadPictures().isEmpty)
        #expect(try store.unreadPictures().isEmpty)
    }

    @Test func positionsUseStableIdentifiersAndReadLegacyLabels() throws {
        for (position, old, id) in [(ClipPosition.pointer, "At the pointer", "pointer"),
                                    (.middle, "Middle of the screen", "middle"), (.last, "Where it was last", "last")] {
            #expect(try JSONDecoder().decode(ClipPosition.self, from: JSONEncoder().encode(old)) == position)
            #expect(try JSONEncoder().encode(position) == JSONEncoder().encode(id))
        }
    }
}

extension NotebookDeskTests {
    @Test func undoHintAndCommandExpireTogether() async throws {
        let clips = try #require(desk.clips), window = ClipWindow(desk, testing: true)
        desk.change { $0.enabled = true }
        defer { window.close() }
        try await clips.add(text: "temporary")
        window.begin()
        await window.load()
        #expect(window.key(51, "", .command))
        await window.action?.value
        #expect(window.message?.contains("Undo") == true)
        window.expireDeletions(at: .now + 6)
        #expect(window.message == nil && !window.key(6, "z", .command))
    }

    @Test func secureInputBeforeThePanelTakesFocusIsEnoughToStopPasting() async throws {
        let clips = try #require(desk.clips), window = ClipWindow(desk, testing: true)
        desk.change { $0.enabled = true }
        defer { window.close() }
        try await clips.add(text: "safe")
        var secure = true, posts = 0
        window.paster = Paster(front: { PasteTarget(pid: 424242) }, secure: { secure }, permitted: { true },
                               key: { 9 }, post: { _, _ in posts += 1; return true })
        window.begin()
        secure = false
        await window.load()
        window.choose(0, [])
        await window.action?.value
        #expect(posts == 0 && board.string(forType: .string) == "safe")
    }

    @Test func onlyAPinGoesIntoAPasswordField() async throws {
        let clips = try #require(desk.clips), window = ClipWindow(desk, testing: true)
        desk.change { $0.enabled = true }
        defer { window.close() }
        let pin = try store.addBlock(to: nil, body: "pinned word")
        try store.setPinKey(pin, "i")
        try await clips.add(text: "ordinary")
        var posts: [String?] = [], front = true, secure = true
        window.paster = Paster(front: { front ? PasteTarget(pid: 424242) : nil }, secure: { secure }, permitted: { true }, key: { 9 },
                               post: { [board] _, _ in posts.append(board.string(forType: .string)); return true })
        func pick(_ title: String) async throws {
            window.begin()
            await window.load()
            window.choose(try #require(window.rows.firstIndex { $0.title == title }), [])
            await window.action?.value
        }
        try await pick("ordinary")
        #expect(posts.isEmpty && board.string(forType: .string) == "ordinary")
        try await pick("pinned word")
        #expect(posts == ["pinned word"])
        // By its letter as well
        window.begin()
        await window.load()
        #expect(window.key(34, "i", .command))
        await window.action?.value
        #expect(posts == ["pinned word", "pinned word"])
        // Every other guard still counts for a pin.
        window.begin()
        await window.load()
        front = false
        window.choose(try #require(window.rows.firstIndex { $0.title == "pinned word" }), [])
        await window.action?.value
        #expect(posts.count == 2)
        front = true
        // The password field can also get the keyboard while the window is open.
        for (title, count) in [("ordinary", 2), ("pinned word", 3)] {
            secure = false
            window.begin()
            await window.load()
            secure = true
            window.choose(try #require(window.rows.firstIndex { $0.title == title }), [])
            await window.action?.value
            #expect(posts.count == count, "\(title)")
        }
        // A Return before the list is there picks something nobody has seen.
        try await clips.clear()
        window.begin()
        window.chooseWhenReady(nil, [])
        await window.load()
        await window.action?.value
        #expect(posts.count == 3 && board.string(forType: .string) == "pinned word")
    }
}

extension NotebookDeskTests {
    @Test func pinTwiceFollowsTheNewIDsEvenWithOtherPins() async throws {
        let clips = try #require(desk.clips), window = ClipWindow(desk, testing: true)
        desk.change { $0.enabled = true }
        defer { window.close() }
        try store.addBlock(to: nil, body: "existing")
        let original = try await clips.add(text: "older")
        try await clips.add(text: "newer")
        window.begin()
        await window.load()
        #expect(window.key(125, "", []))
        #expect(window.current?.id == .clip(original.id))
        #expect(window.key(35, "p", .command))
        await window.action?.value
        #expect(window.current?.title == "older" && window.current?.pinned == true)
        #expect(window.key(35, "p", .command))
        await window.action?.value
        let returned = try #require(try await clips.list().first)
        #expect(returned.text == "older" && returned.id != original.id)
        #expect(window.current?.id == .clip(returned.id) && window.selected == 1)
        #expect(try store.pins().count == 1)
    }
}

extension NotebookDeskTests {
    @Test func pinLettersBeyondTheListAndDuringSearch() async throws {
        let clips = try #require(desk.clips), window = ClipWindow(desk, testing: true)
        defer { window.close() }
        desk.change { $0.enabled = true }
        let rich = CopyFormats(html: Data("<b>earlier</b>".utf8))
        let copy = try await clips.add(text: "earlier", formats: rich)
        let id = try await store.pin(copy, from: clips)
        try store.setPinKey(id, "b")
        for i in 0..<101 { try store.addBlock(to: nil, body: "Later \(i)") }
        try await clips.add(text: "Ordinary")
        window.begin()
        await window.load()
        #expect(window.hasMorePins && !window.rows.contains { $0.id == .item(.block(id)) })
        #expect(!window.key(8, "c", .command) && !window.key(7, "x", .command))
        #expect(window.key(40, "k", .option) && window.message == "Pin it first with ⌘P.")
        #expect(window.key(115, "", []) && window.key(40, "k", .option))
        #expect(window.key(11, "b", []) && window.message?.contains("earlier") == true)
        #expect(window.key(53, "", []) && window.open && window.message == nil)
        #expect(window.key(40, "k", .option) && window.key(8, "c", .command))
        await window.load()
        #expect(window.current?.spoken(at: 0, of: 100).contains("Command C") == true)
        #expect(window.key(40, "k", .option) && window.key(51, "", []))
        #expect(try store.shortcuts()["c"] == nil)
        window.first = 57
        window.query = "Ordinary"
        let search = Task { await window.load() }
        window.chooseWhenReady(1, [])
        #expect(window.key(11, "b", .command, repeating: true) && window.action == nil)
        #expect(window.key(11, "b", [.command, .option]))
        #expect(window.key(11, "b", [.command, .shift]))
        await window.action?.value
        await search.value
        #expect(!window.open && board.data(forType: .html) == rich.html)
        window.begin()
        window.query = "earlier"
        await window.load()
        #expect(window.current?.pinKey == "b")
        #expect(window.key(11, "b", [.command, .shift, .option]))
        await window.action?.value
        #expect(board.string(forType: .string) == "earlier" && board.data(forType: .html) == nil)
        window.begin()
        #expect(window.key(11, "b", .command))
        board.clearContents()
        await window.action?.value
        #expect(window.open && board.string(forType: .string) == nil)
        #expect(window.key(11, "b", .command))
        window.close()
        #expect(board.string(forType: .string) == nil)
    }
}

extension NotebookDeskTests {
    @Test func assignmentEndsWhenTheContextChanges() async throws {
        let window = ClipWindow(desk, testing: true)
        defer { window.close() }
        try store.addBlock(to: nil, body: "First")
        try store.addBlock(to: nil, body: "Second")
        window.begin()
        window.query = "First"
        await window.load()
        #expect(window.key(40, "k", .option))
        window.query = ""
        #expect(!window.key(11, "b", []))
        await window.load()
        #expect(window.key(40, "k", .option))
        window.preview.toggle()
        #expect(!window.key(8, "c", []))
        window.preview = false
        #expect(window.key(40, "k", .option))
        guard case .item(.block(let id)) = window.current?.id else { Issue.record("Missing pin"); return }
        try store.delete(.block(id))
        await window.load()
        #expect(!window.key(2, "d", []))
        #expect(try store.shortcuts().isEmpty)
    }
}

extension NotebookDeskTests {
    @Test(arguments: ["DVORAK-QWERTYCMD", "Russian", "Greek", "Hebrew", "Devanagari"])
    func layoutLetters(_ name: String) async throws {
        let filter = [kTISPropertyInputSourceID: "com.apple.keylayout." + name] as CFDictionary
        let layouts = TISCreateInputSourceList(filter, true).takeRetainedValue() as! [TISInputSource]
        let layout = try #require(layouts.first)
        let pointer = try #require(TISGetInputSourceProperty(layout, kTISPropertyUnicodeKeyLayoutData))
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        let window = ClipWindow(desk, testing: true)
        defer { window.close() }
        func press(_ code: Int, _ flags: NSEvent.ModifierFlags) -> Bool {
            func letters(_ mask: Int) -> String {
                data.withUnsafeBytes { bytes in
                    var dead: UInt32 = 0, count = 0, text = [UniChar](repeating: 0, count: 8)
                    let status = UCKeyTranslate(bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(code),
                        UInt16(kUCKeyActionDown), UInt32(mask >> 8), UInt32(LMGetKbdType()),
                        OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, text.count, &count, &text)
                    return status == noErr ? String(utf16CodeUnits: text, count: count) : ""
                }
            }
            return window.key(code, letters(0), flags, commandLetter: letters(cmdKey))
        }
        desk.change { $0.enabled = true }
        let pin = try store.addBlock(to: nil, body: "Example")
        window.begin()
        await window.load()
        #expect(press(kVK_ANSI_K, .option))
        #expect(press(kVK_ANSI_B, []))
        #expect(try store.shortcuts()["b"]?.id == pin)
        #expect(press(kVK_ANSI_Y, .command) && window.preview)
        #expect(press(kVK_ANSI_B, [.command, .option]))
        await window.action?.value
        #expect(board.string(forType: .string) == "Example")
        window.begin()
        await window.load()
        #expect(press(kVK_ANSI_P, .command))
        await window.action?.value
        #expect(window.current?.pinned == false)
        #expect(window.key(kVK_Delete, "", .command))
        await window.action?.value
        #expect(press(kVK_ANSI_Z, .command))
        await window.action?.value
        #expect(window.current?.title == "Example")
    }
}

extension NotebookDeskTests {
    @Test func assignmentCannotSurviveFailedClickOrMorePins() async throws {
        let clips = try #require(desk.clips)
        desk.change { $0.enabled = true }
        let url = home.root.appending(path: "missing.txt")
        let id = try await store.pin(clips.add(text: "missing.txt", formats: .init(files: [url])), from: clips)
        let window = ClipWindow(desk, testing: true)
        defer { window.close() }
        window.begin()
        await window.load()
        #expect(window.key(40, "k", .option))
        window.choose(window.selected, [])
        await window.action?.value
        #expect(window.message?.contains("missing") == true)
        #expect(!window.key(11, "b", []))
        #expect(try store.block(id)?.pinKey == "")
        for i in 1...99 { try store.addBlock(to: nil, body: "Pin \(i)") }
        await window.load()
        #expect(window.hasMorePins && window.key(40, "k", .option))
        window.morePins()
        #expect(window.message == "All pins are shown.")
        #expect(!window.key(8, "c", []))
    }
}

extension NotebookDeskTests {
    private func searchWindow() async throws -> ClipWindow {
        let clips = try #require(desk.clips), window = ClipWindow(desk, testing: true)
        desk.change { $0.enabled = true }
        for text in ["mail mango", "note about the mango", "meadow", "mango", "the long note about a mango and more"] { try await clips.add(text: text) }
        return window
    }
    private func list(_ w: ClipWindow) -> String { "\(w.rows.map(\.title)) selected \(w.selected)" }

    @Test func aSearchStartsWithItsBestMatchUnlessARowWasMeant() async throws {
        for disturbance in ["none", "copy", "preview"] {
            let window = try await searchWindow(); defer { window.close() }
            var place = CGPoint.zero; window.pointer = { place }
            window.begin(); await window.load()
            place.x = 50
            let row = try #require(window.rows.firstIndex { $0.title == "note about the mango" })
            window.point(at: row, window.rows[row].id)
            #expect(window.selected == row && window.isPointed)
            if disturbance == "copy" { try await desk.clips?.add(text: "something else"); await window.load() }
            if disturbance == "preview" { for _ in 0..<2 { #expect(window.key(16, "y", .command)) } }
            #expect(window.current?.title == "note about the mango")
            window.query = "mango"; await window.load()
            #expect(disturbance == "preview" ? window.current?.title == "note about the mango" : window.selected == 0, "\(disturbance): \(list(window))")
        }
    }
    @Test func soItDoesWithEveryLetter() async throws {
        let window = try await searchWindow(); defer { window.close() }
        var place = CGPoint.zero; window.pointer = { place }
        window.begin(); await window.load()
        place.x = 50
        let row = try #require(window.rows.firstIndex { $0.title == "note about the mango" })
        window.point(at: row, window.rows[row].id)
        for end in 1...5 {
            window.query = String("mango".prefix(end)); await window.load()
        }
        #expect(window.selected == 0, "\(list(window))")
    }
    @Test func andWithNothingChosen() async throws {
        let window = try await searchWindow(); defer { window.close() }
        window.pointer = { .zero }
        window.begin(); await window.load()
        window.query = "mango"; await window.load()
        #expect(window.selected == 0, "\(list(window))")
    }
}

extension NotebookDeskTests {
    /// One press of an arrow key, long before a search that doesn't have that row.
    @Test func aRowThatIsNotFoundIsForgotten() async throws {
        let window = try await searchWindow(); defer { window.close() }
        window.pointer = { .zero }
        try await desk.clips?.add(text: "zebra"); try await desk.clips?.add(text: "yak")
        window.begin(); await window.load()
        #expect(window.key(125, "", []) && window.current?.title == "zebra")
        for end in 1...5 {
            window.query = String("mango".prefix(end)); await window.load()
        }
        #expect(window.selected == 0, "\(list(window))")
    }

    @Test func aRowChosenWithAKeyIsKept() async throws {
        let window = try await searchWindow(); defer { window.close() }
        window.pointer = { .zero }
        window.begin(); await window.load()
        while window.current?.title != "note about the mango" { #expect(window.key(125, "", [])) }
        window.query = "mango"; await window.load()
        #expect(window.current?.title == "note about the mango", "\(list(window))")
    }
}

extension NotebookDeskTests {
    @Test func aNewCopyWaitsForTheNextOpening() async throws {
        let window = try await searchWindow(); defer { window.close() }
        window.begin(); await window.load()
        let request = window.request
        try await desk.clips?.add(text: "meanwhile")
        #expect(request != nil && window.request == request)
        window.close()
        #expect(window.request == nil)
        try await desk.clips?.clear()
        window.begin(); await window.load()
        let empty = window.request
        try await desk.clips?.add(text: "the first one")
        #expect(window.request != empty, "nothing to push away in an empty list")
    }

    @Test func aCopyMadeJustBeforeOpeningIsThere() async throws {
        let window = try await searchWindow(); defer { window.close() }
        board.clearContents()
        board.setString("a moment ago", forType: .string)
        window.begin(); await window.load()
        #expect(window.current?.title == "a moment ago", "\(list(window))")
    }

    @Test func aPinShowsItsNewLetterWithoutANewList() async throws {
        let window = try await searchWindow(); defer { window.close() }
        let pin = try store.addBlock(to: nil, body: "pinned")
        window.begin(); await window.load()
        window.assign(pin, "b")
        #expect(window.rows.first?.pinKey == "b" && window.shortcuts["b"]?.id == pin)
        window.assign(pin, "")
        #expect(window.rows.first?.pinKey == "" && window.shortcuts.isEmpty)
    }

    @Test func onlyAnotherRealAppClosesTheWindow() async throws {
        let window = try await searchWindow(); defer { window.close() }
        let writer = PasteTarget(pid: 424242)
        var front = writer, posts = 0, held = false
        var meanwhile: () -> Void = {}
        window.paster = Paster(front: { front }, secure: { false }, permitted: { true }, modifiersHeld: { held },
                               wait: { held = false; meanwhile() }, key: { 9 }, post: { _, _ in posts += 1; return true })
        func pick(_ during: @escaping () -> Void) async {
            window.begin(); await window.load()
            (held, meanwhile) = (true, during)
            window.choose(0, [])
            await window.action?.value
        }
        window.begin(); await window.load()
        window.came(424241, isRegular: false)
        window.came(writer.pid, isRegular: true)
        #expect(window.open)
        await pick { window.came(424241, isRegular: false); window.came(writer.pid, isRegular: true) }
        #expect(posts == 1, "a helper that leaves again doesn’t stop the paste")
        await pick { front = PasteTarget(pid: 424241); window.came(424241, isRegular: false) }
        #expect(posts == 1, "one that stays gets nothing")
        front = writer
        await pick { window.came(424240, isRegular: true); window.came(writer.pid, isRegular: true) }
        #expect(posts == 1, "nor does an app somebody went away from and came back to")
        window.begin(); await window.load()
        window.came(424240, isRegular: true)
        #expect(!window.open && window.rows.isEmpty)
        // While a pin is being saved, the window closes right after.
        window.begin(); await window.load()
        #expect(window.key(35, "p", .command))
        window.came(424240, isRegular: true)
        await window.action?.value
        #expect(try !window.open && store.pins().count == 1)
        // Verso was the active app and steps back for the window: the app behind it comes forward by itself.
        window.paster.front = { nil }
        window.isInFront = { true }
        window.begin(); await window.load()
        window.came(writer.pid, isRegular: true)
        #expect(window.open)
        #expect(window.key(35, "p", .command))
        await window.action?.value
        #expect(window.open)
        window.came(424240, isRegular: true)
        #expect(!window.open && posts == 1)
        // The pinned main window only had the keyboard. The first app that comes is somewhere else already.
        window.isInFront = { false }
        window.begin(); await window.load()
        window.came(writer.pid, isRegular: true)
        #expect(!window.open && posts == 1)
    }

    @Test func returnNeverMeansTheCopyBeforeTheOneThatIsStillBeingRead() async throws {
        let window = try await searchWindow(); defer { window.close() }
        let count = board.changeCount
        // Until the test is over, however slow the Mac is.
        let reading = Task<Void, Never> { try? await Task.sleep(for: .seconds(120)) }
        defer { reading.cancel() }
        desk.saving = reading
        window.begin()
        let loading = Task { await window.load() }
        try await Task.sleep(for: .milliseconds(100))
        _ = window.key(36, "", [])
        await loading.value
        await window.action?.value
        #expect(window.open && board.changeCount == count && window.message != nil && !window.rows.isEmpty)
    }

    @Test func theLastResultsStayButCannotBeChosen() async throws {
        let window = try await searchWindow(); defer { window.close() }
        window.begin()
        window.query = "meadow"; await window.load()
        window.query = "mango"
        let count = board.changeCount
        #expect(window.rows.map(\.title) == ["meadow"] && window.current == nil)
        window.choose(0, [])
        #expect(window.action == nil && window.key(36, "", []) && window.action == nil && board.changeCount == count)
        await window.load()
        await window.action?.value
        #expect(board.string(forType: .string)?.contains("mango") == true)
    }
}
