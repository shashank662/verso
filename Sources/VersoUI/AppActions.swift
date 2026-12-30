import Foundation
import VersoCore

/// Things only the app itself can do. Nothing has a default, so the compiler asks for whatever is left out.
@MainActor struct AppActions {
    var featureChanged: (Feature, Bool) -> Void
    var savedWhileOff: (Feature) -> Void
    var willAnswer: () -> Void
    var onActivity: () -> Void
    var quitByHand: @MainActor () -> Void
    var restart: @MainActor () -> Void
    var closePanel: () -> Void
    var tabChanged: () -> Void
    var askToNotify: () -> Void
    var chooseIcon: () -> Void
    var chooseFolder: () -> Void
    var useIcon: (URL?) -> Void
    var learnMoves: (URL) -> Void
    /// Shows on the icon that something went well. Plays the first of these that has an animation.
    var happy: ([Pose]) -> Void
    var removeAnimations: () -> Void
    var removeResting: (Pose) -> Void
    var renameCharacter: (String, String) -> Bool
    var usePose: (Pose, URL?) -> Void
    var choosePose: (Pose) -> Void
    var tryPose: (Pose) -> Void
    var become: (String) -> Void
    var chooseSpider: () -> Void
    var forget: (String) -> Void
    /// Asks the questions of the first start again.
    var setUp: () -> Void
    /// Takes over what somebody has on this Mac anyway: a command line tool’s sign-in, or the notes of Wispr Flow.
    var connect: (WatchDraft.Kind) async -> Void
    var tryFestival: (Festival) -> Void
    var recordShortcut: (Bool) -> Void
    /// Whether anybody is at the Mac. What is on the screen has not been read by itself.
    var isAttended: () -> Bool
    /// Shows an item in its own page.
    var reveal: (Doing.Target) -> Void
    /// Opens everything about one item in the small window. True for one that has just been added.
    var edit: (Doing.Target, Bool) -> Void
    /// Says it beside the figure, with the way back, because the window it would be in is closed.
    var saidElsewhere: (String, @escaping @MainActor () -> Void) -> Void
    /// Opens Settings where the iPhone is.
    var setUpPhone: () -> Void

    /// Until the app is connected, and for tests that only need some of them.
    static var none: AppActions {
        AppActions(
            featureChanged: { _, _ in },
            savedWhileOff: { _ in },
            willAnswer: {},
            onActivity: {},
            quitByHand: {},
            restart: {},
            closePanel: {},
            tabChanged: {},
            askToNotify: {},
            chooseIcon: {},
            chooseFolder: {},
            useIcon: { _ in },
            learnMoves: { _ in },
            happy: { _ in },
            removeAnimations: {},
            removeResting: { _ in },
            renameCharacter: { _, _ in false },
            usePose: { _, _ in },
            choosePose: { _ in },
            tryPose: { _ in },
            become: { _ in },
            chooseSpider: {},
            forget: { _ in },
            setUp: {},
            connect: { _ in },
            tryFestival: { _ in },
            recordShortcut: { _ in },
            isAttended: { true },
            reveal: { _ in },
            edit: { _, _ in },
            saidElsewhere: { _, _ in },
            setUpPhone: {}
        )
    }
}
