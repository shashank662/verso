import AppKit
import VersoCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class Wardrobe {
    private unowned let controller: Controller
    private let iconWindow: IconWindow
    private let prefs: Preferences
    private let model: AppModel
    private let store: Store
    let pictures: CharacterImports
    private var sampling: Task<Void, Never>?

    init(_ controller: Controller, pictures: CharacterImports) {
        self.controller = controller
        iconWindow = controller.iconWindow
        prefs = controller.prefs
        model = controller.model
        store = controller.store
        self.pictures = pictures
    }

    func start() {
        sampling = Task { [pictures] in await pictures.sampleOldPictures() }
        pictures.finishRemovals()
    }

    func stopImports() {
        pictures.cancel()
        sampling?.cancel()
    }
}
