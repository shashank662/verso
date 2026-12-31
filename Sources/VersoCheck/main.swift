import AppKit
@testable import VersoCore
@testable import VersoUI

// Developer tool. Opens the real windows with made-up data in a temporary folder.
//   VersoCheck shots <folder> dark|light [names] [theme]    pictures of every screen, or only the named ones
//   VersoCheck glass <folder> dark|light [opacity…]  the panel over white, black and busy backdrops
//   VersoCheck speech <folder> <picture>             the icon says something, over a backdrop of its own, moment by moment
//   VersoCheck prompts                               every animation prompt, as the Markdown in Support/
//   VersoCheck sheet <picture> <pose> <folder>       cuts a sprite sheet apart and shows the result on four backgrounds
//   VersoCheck outfit <idle.rest.png> <festive.png>… <out.png>    compares the resting outfits and blinks
//   VersoCheck realkeys [minutes]                    types for two seconds in the real window, once nobody is using the Mac
//   VersoCheck gitlab                                asks the real GitLab once, with glab's sign-in, and prints how much came back
//   VersoCheck ask claude|chatgpt|antigravity <question> [session]   really asks, with your sign-in, and prints what comes back
//   VersoCheck prompt claude|chatgpt|antigravity <request>          really has a prompt written, with your sign-in
//   VersoCheck sessions                              how many sessions of Claude Code, Codex and T3 Code are on this Mac, and how long looking takes
//   VersoCheck threads <project> [thread]            how many threads T3 Code has there, and how much was said in one of them
//   VersoCheck sky                                  checks the lock screen space with a transparent window
//   VersoCheck drive [names]     clicks, drags and types through the main journeys, and checks the results

SmoothJob.runIfAsked()
setvbuf(stdout, nil, _IOLBF, 0)
let arguments = Array(CommandLine.arguments.dropFirst())
let app = NSApplication.shared
// Can never become the active app, so whoever is using this Mac keeps their focus. Only the real-keyboard test may.
app.setActivationPolicy(arguments.first == "realkeys" ? .accessory : .prohibited)
if arguments == ["quit-on-signal"] {
    let delegate = Quitting()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
    exit(1)
}
app.mainMenu = VersoApp.menu()
VersoApp.keepItSimple()

/// Tests must never take the keyboard away from whoever is using this Mac. A window that is clicked normally asks for it,
/// so these windows are not able to have it at all. They are only told that they do.
func replace(_ type: AnyClass, _ selector: String, _ encoding: String, _ body: Any) {
    class_replaceMethod(type, NSSelectorFromString(selector), imp_implementationWithBlock(body), encoding)
}
let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
let no: @convention(block) (AnyObject) -> Bool = { _ in false }
let nothing: @convention(block) (AnyObject) -> Void = { _ in }
let nothingWithSender: @convention(block) (AnyObject, AnyObject?) -> Void = { _, _ in }
let acceptsClick: @convention(block) (AnyObject, AnyObject?) -> Bool = { _, _ in true }
if arguments.first != "realkeys" {
    replace(FloatingPanel.self, "isKeyWindow", "B@:", yes)
    replace(FloatingPanel.self, "canBecomeKeyWindow", "B@:", no)
    replace(FloatingPanel.self, "makeKeyWindow", "v@:", nothing)
    replace(FloatingPanel.self, "makeKeyAndOrderFront:", "v@:@", nothingWithSender)
    // Without the keyboard, a window swallows the first click unless its views say otherwise.
    replace(NSView.self, "acceptsFirstMouse:", "B@:@", acceptsClick)
    MenuHand.keepShut()
}

/// No journey may open a page, the Finder or another app on the screen of whoever is at this Mac. Verso's own door stays shut in a
/// test, and this is the net below it: macOS is never asked at all, and what was tried is written down.
@MainActor
func stretchNet() {
    let type: AnyClass = object_getClass(NSWorkspace.shared) ?? NSWorkspace.self
    func catches(_ selector: String, _ encoding: String, _ body: Any) {
        let name = NSSelectorFromString(selector), new = imp_implementationWithBlock(body)
        precondition(class_getInstanceMethod(type, name) != nil, "\(selector) has another name now")
        class_replaceMethod(type, name, new, encoding)
        precondition(class_getMethodImplementation(type, name) == new, "\(selector) could still open something")
    }
    func note(_ what: Any?) { MainActor.assumeIsolated { Drive.wentOut.append(String(describing: what ?? "nothing")) } }
    typealias Answer = @convention(block) (AnyObject?, NSError?) -> Void
    let failed = NSError(domain: "VersoCheck", code: 1)
    let one: @convention(block) (AnyObject, NSURL) -> Bool = { _, url in note(url); return false }
    let oneLater: @convention(block) (AnyObject, NSURL, AnyObject?, Answer?) -> Void = { _, url, _, answer in note(url); answer?(nil, failed) }
    let someIn: @convention(block) (AnyObject, NSArray, NSURL, AnyObject?, Answer?) -> Void = { _, urls, _, _, answer in note(urls); answer?(nil, failed) }
    let shown: @convention(block) (AnyObject, NSArray) -> Void = { _, files in note(files) }
    let selected: @convention(block) (AnyObject, NSString?, NSString) -> Bool = { _, file, _ in note(file); return false }
    catches("openURL:", "B@:@", one)
    catches("openURL:configuration:completionHandler:", "v@:@@@?", oneLater)
    catches("openURLs:withApplicationAtURL:configuration:completionHandler:", "v@:@@@@?", someIn)
    catches("openApplicationAtURL:configuration:completionHandler:", "v@:@@@?", oneLater)
    catches("activateFileViewerSelectingURLs:", "v@:@", shown)
    catches("selectFile:inFileViewerRootedAtPath:", "B@:@@", selected)
}
stretchNet()

/// Keeps test windows out of the way: invisible, and clicks go through them to whatever the person here is doing.
/// The glass test is the only one that has to be seen.
if !["glass", "speech"].contains(arguments.first) {
    let selector = #selector(NSWindow.orderFrontRegardless)
    typealias Order = @convention(c) (NSWindow, Selector) -> Void
    let original = unsafeBitCast(class_getMethodImplementation(FloatingPanel.self, selector)!, to: Order.self)
    let fadeOut = unsafeBitCast(class_getMethodImplementation(NSWindow.self, #selector(setter: NSWindow.alphaValue))!, to: (@convention(c) (NSWindow, Selector, CGFloat) -> Void).self)
    let originalFadeOf: (NSWindow) -> Void = { fadeOut($0, #selector(setter: NSWindow.alphaValue), 0) }
    let clicks = #selector(setter: NSWindow.ignoresMouseEvents)
    typealias Ignore = @convention(c) (NSWindow, Selector, Bool) -> Void
    let ignore = unsafeBitCast(class_getMethodImplementation(NSWindow.self, clicks)!, to: Ignore.self)
    let through: @convention(block) (NSWindow, Bool) -> Void = { window, wanted in
        MainActor.assumeIsolated { Shell2.passesClicks[ObjectIdentifier(window)] = wanted }
        ignore(window, clicks, true)
    }
    class_replaceMethod(FloatingPanel.self, clicks, imp_implementationWithBlock(through), "v@:B")
    let ghost: @convention(block) (NSWindow) -> Void = { window in
        MainActor.assumeIsolated { originalFadeOf(window); ignore(window, clicks, true) }
        original(window, selector)
        // Better no test than one in somebody’s way.
        MainActor.assumeIsolated { precondition(window.alphaValue == 0 && window.ignoresMouseEvents, "A test window can be seen") }
    }
    // Adding does nothing where a class has a method of its own already, so these replace it.
    class_replaceMethod(FloatingPanel.self, selector, imp_implementationWithBlock(ghost), "v@:")
    // Even the last two frames of a closing window must stay invisible.
    let fading = #selector(setter: NSWindow.alphaValue)
    typealias Fade = @convention(c) (NSWindow, Selector, CGFloat) -> Void
    let originalFade = unsafeBitCast(class_getMethodImplementation(NSWindow.self, fading)!, to: Fade.self)
    let unseen: @convention(block) (NSWindow, CGFloat) -> Void = { window, wanted in
        MainActor.assumeIsolated { Shell2.solidity[ObjectIdentifier(window)] = wanted }
        originalFade(window, fading, 0)
    }
    class_replaceMethod(FloatingPanel.self, fading, imp_implementationWithBlock(unseen), "v@:d")
    // What is attached to another window, such as the stage of a character, comes up with it and is never told to.
    let attaching = #selector(NSWindow.addChildWindow(_:ordered:))
    typealias Attach = @convention(c) (NSWindow, Selector, NSWindow, Int) -> Void
    let attach = unsafeBitCast(class_getMethodImplementation(FloatingPanel.self, attaching)!, to: Attach.self)
    let hidden: @convention(block) (NSWindow, NSWindow, Int) -> Void = { window, child, place in
        MainActor.assumeIsolated { originalFadeOf(child); ignore(child, clicks, true) }
        attach(window, attaching, child, place)
    }
    class_replaceMethod(FloatingPanel.self, attaching, imp_implementationWithBlock(hidden), "v@:@q")
}

@MainActor
enum Shell2 {
    /// What the app asked for, even before the window has a number.
    static var passesClicks: [ObjectIdentifier: Bool] = [:]
    static var solidity: [ObjectIdentifier: CGFloat] = [:]
    static func say(_ text: String) -> URL? {
        let file = FileManager.default.temporaryDirectory.appending(path: "verso-say-\(getpid())")
        let speech = Process()
        speech.executableURL = URL(filePath: "/usr/bin/say")
        speech.arguments = ["-o", file.path + ".aac", "--file-format=adts", "--data-format=aac", text]
        guard (try? speech.run()) != nil else { return nil }
        // With the display off the voice never answers, and the journeys do without a recording.
        let deadline = ContinuousClock.now + .seconds(20)
        while speech.isRunning, ContinuousClock.now < deadline { usleep(50_000) }
        guard !speech.isRunning else { speech.terminate(); return nil }
        return speech.terminationStatus == 0 ? URL(filePath: file.path + ".aac") : nil
    }

    /// A picture of one window, drawn by the window itself, so nothing else on the screen is ever captured.
    static func shoot(_ window: NSWindow, _ file: String) {
        guard let view = window.contentView, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        window.displayIfNeeded()
        view.cacheDisplay(in: view.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?.write(to: URL(filePath: file))
    }
}

@MainActor
func makeController(demo: Bool = true, at existing: Home? = nil, secrets: any Secrets = MemorySecrets(), pushover: any PhoneLine = PretendPhone(), line: (any AssistantLine)? = nil, mail: (any MailLine)? = nil, notion: Notion = PretendNotion().client, isNew: Bool = false) async throws -> Controller {
    let home = existing ?? Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-check-\(UUID().uuidString)", directoryHint: .isDirectory))
    let controller = try Controller(home: home, notifier: FakeNotifier(), secrets: secrets, pushover: pushover, line: line, mail: mail, notion: notion, isTest: true)
    // Otherwise the first thing on screen would be the questions for somebody new.
    if !isNew { controller.prefs.hasMet = true }
    // Neither what starts at login on this Mac nor its sign-ins have anything to do with a test.
    var startsAtLogin = false
    controller.model.login = ({ startsAtLogin }, { startsAtLogin = $0 })
    controller.model.glab = ({ [] }, { [] })
    controller.model.gh = ({ [] }, { [] })
    controller.model.ghToken = { _ in nil }
    controller.prefs.transcribes = false
    // Most journeys look at what macOS is given. That Verso says everything itself has one of its own.
    if existing == nil { controller.prefs.usesBubble = false }
    RowButtonsForTests.areAlwaysMade = true
    controller.isHere = { true }
    controller.idleTime = { 0 }
    controller.giveKeyboard = { _ in }
    if demo { try await Demo.fill(controller.store, voice: Shell2.say("What if the quiz page preloaded the next question while the student is still answering the current one?")) }
    return controller
}

/// Reads the notes that Wispr Flow really has on this Mac, and says how much it understood. Nothing of what is in them.
func wispr() async {
    var watch = Watch(id: 1, name: "Wispr Flow", source: .wispr, rule: .everything, every: 120)
    for round in 1...3 {
        let start = ContinuousClock.now, result = await Checker().check(.wispr, etag: watch.state.value == nil ? nil : watch.state.etag, known: watch.state), took = ContinuousClock.now - start
        let (state, alert) = WatchJudge.judge(watch, result, now: .now)
        watch.state = state
        print("look \(round): \(took.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1)))), \(state.value ?? "nothing"), problem \(state.problem ?? "none"), \(alert == nil ? "nothing to tell" : "tells the latest")")
        guard case .found(let seen) = result else { continue }
        for item in seen.news ?? [] {
            let alert = item.alert
            func count(_ whose: Todo.Whose) -> Int { alert.todos.count { $0.whose == whose } }
            print("   \(alert.details.first?.value ?? "?"): title \(alert.title.count - 17) letters, gist \(alert.body.count), to-dos \(alert.todos.count) (mine \(count(.mine)), others \(count(.others)), unclear \(count(.unclear))), \(alert.level.rawValue), link \(alert.link?.contains("/shared/") == true ? "to the meeting" : "to the page"), leftover marks \((alert.todos.map(\.text) + [alert.body]).count { $0.contains("<@") || $0.contains("**") })")
        }
    }
}

/// Only counts and times. Neither the token nor what the pipelines are about.
func gitLab() async {
    for signIn in await GitLabTool.signIns() {
        let checker = Checker(), headers = ["PRIVATE-TOKEN": signIn.token]
        var watch = Watch(id: 1, name: "GitLab", source: .gitlab(server: signIn.server), rule: .everything, every: 120)
        print("\(signIn.server), a token of \(signIn.token.count) characters")
        for round in 1...3 {
            let start = ContinuousClock.now
            // The second time, as if the last look had been two days ago.
            if round == 2 { watch.state.gitlab?.askedAt = Date.now.addingTimeInterval(-2 * 86400) }
            let result = await checker.check(watch.source, headers: headers, known: watch.state), took = ContinuousClock.now - start
            let (state, alert) = WatchJudge.judge(watch, result, now: .now)
            if case .found(let seen) = result {
                print("  \(round): \(seen.value), \(seen.news?.count ?? 0) listed, \(took.formatted(.units(allowed: [.milliseconds]))), next look in \(Int(WatchJudge.delay(after: result, for: watch, state: state))) s, alert: \(alert.map { "\($0.level) with \($0.details.count) details, link \($0.link != nil)" } ?? "none")")
                print("     knows \(seen.gitlab?.projects.count ?? 0) projects, server clock \(seen.gitlab?.askedAt.map { String(format: "%+.1f s", $0.timeIntervalSinceNow) } ?? "none")")
                if round == 2 { print("     kinds: \(Dictionary(grouping: seen.news ?? []) { "\($0.alert.level)" }.mapValues(\.count))") }
            } else { print("  \(round): \(result)") }
            watch.state = state
        }
        print("  a wrong token: \(await checker.check(watch.source, headers: ["PRIVATE-TOKEN": "glpat-wrong"], known: watch.state))")
    }
}

Task { @MainActor in
    do {
        switch arguments.first {
        case "shots" where arguments.count >= 3: try await Shots.run(folder: arguments[1], theme: arguments[2], only: arguments.count > 3 ? arguments[3] : nil, palette: arguments.count > 4 ? arguments[4] : nil)
        case "glass" where arguments.count >= 3: try await GlassTest.run(folder: arguments[1], theme: arguments[2], opacities: arguments.dropFirst(3).isEmpty ? [nil] : arguments.dropFirst(3).map { Double($0) })
        case "speech" where arguments.count >= 3: try await GlassTest.speech(folder: arguments[1], icon: arguments[2])
        case "prompts": SheetTool.prompts()
        case "sheet" where arguments.count >= 4: try SheetTool.run(arguments[1], pose: arguments[2], folder: arguments[3])
        case "check" where arguments.count >= 3: exit(try SheetTool.check(Array(arguments[2...]), preview: arguments[1]) ? 0 : 1)
        case "names": print(Pose.set.map(\.rawValue).joined(separator: " "))
        case "brief": SheetTool.brief(skipping: Array(arguments.dropFirst()))
        case "appicon" where arguments.count >= 2: try SheetTool.appIcon(folder: arguments[1])
        case "rest" where arguments.count >= 3: try SheetTool.rest(arguments[1], folder: arguments[2])
        case "outfit" where arguments.count >= 4: try SheetTool.outfit(arguments[1], Array(arguments.dropFirst(2).dropLast()), to: arguments[arguments.count - 1])
        case "moves" where arguments.count >= 3: try SheetTool.moves(Array(arguments[2...]), to: arguments[1])
        case "strip" where arguments.count >= 4: try SheetTool.strip(idle: arguments[1], acts: Array(arguments[3...]), to: arguments[2])
        case "wear" where arguments.count >= 2: try await SheetTool.wear(arguments.dropFirst().first ?? "", as: arguments.count > 2 ? arguments[2] : "idle")
        case "realkeys": try await RealKeys.run(minutes: arguments.dropFirst().first.flatMap(Double.init) ?? 10)
        case "scenes" where arguments.count >= 2: try await SceneFilm.scenes(to: arguments[1], figure: arguments.count > 2 ? arguments[2] : nil, only: arguments.count > 3 ? arguments[3] : nil)
        case "magic" where arguments.count >= 2: try SceneFilm.magic(to: arguments[1])
        case "gitlab": await gitLab()
        case "ask" where arguments.count >= 3: await Asking.ask(arguments[1], arguments[2], session: arguments.count > 3 ? arguments[3] : "")
        case "prompt" where arguments.count >= 3: await Asking.prompt(arguments[1], arguments[2])
        case "sessions": await Asking.sessions()
        case "threads" where arguments.count >= 2: await Asking.threads(arguments[1], arguments.dropFirst(2).first)
        case "wispr": await wispr()
        case "sky": try sky()
        case "drive": try await Drive.run(only: Array(arguments.dropFirst()))
        default:
            print("usage: VersoCheck shots <folder> dark|light [names] | drive [names] | check <preview folder> <sheets…>")
            if let command = arguments.first, !["help", "-h", "--help"].contains(command) { exit(EX_USAGE) }
        }
        exit(Drive.failures == 0 ? 0 : 1)
    } catch let problem as CheckProblem { print("failed: \(problem.message)"); exit(1) }
    catch { print("failed: \(error)"); exit(1) }
}
app.run()
