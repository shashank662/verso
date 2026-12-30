import SwiftUI
import VersoCore

/// Settings with its search field. What fits is shown in place of the page and works right there.
struct SettingsPage: View {
    let model: AppModel
    @State private var languages: [Locale] = []
    /// Somebody came to connect their iPhone. All the steps fit into the smallest window, but not with the field above them.
    /// It comes with ⌘F or its button. Whoever found the steps by searching keeps the field they searched with.
    @State private var isAboutPhone: Bool
    @State private var asked: Int

    init(model: AppModel) {
        self.model = model
        (_isAboutPhone, _asked) = (State(initialValue: model.phone.isLookedFor && model.hasPhoneNews && model.settingsText.isEmpty), State(initialValue: model.settingsFocus))
    }

    var body: some View {
        let isSearching = model.isFindingSettings, isAway = isAboutPhone && asked == model.settingsFocus
        VStack(spacing: 0) {
            SettingsField(model: model)
                .frame(height: isAway ? 0 : nil).opacity(isAway ? 0 : 1).disabled(isAway).accessibilityHidden(isAway)
            ZStack(alignment: .top) {
                // It stays underneath, and so it is where it was once the search is over.
                SettingsView(model: model, languages: languages, isCovered: isSearching)
                    .disabled(isSearching).opacity(isSearching ? 0 : 1).allowsHitTesting(!isSearching).accessibilityHidden(isSearching)
                if isSearching { SettingsResults(model: model, languages: languages) }
            }
        }
        .task(id: model.prefs.isOn(.ideas)) { if model.prefs.isOn(.ideas) { languages = await Transcriber.languages() } }
    }
}

private struct SettingsField: View {
    @Bindable var model: AppModel
    @FocusState private var isFocused: Bool

    var body: some View {
        SearchField(prompt: "Search settings", text: $model.settingsText, focus: $isFocused)
            .padding(.horizontal, Theme.gutter).padding(.bottom, 10)
            .frame(maxWidth: 560).frame(maxWidth: .infinity)
            .onChange(of: model.settingsFocus) {
                // Let go first, so that macOS selects what is there and the next word takes its place.
                isFocused = false
                Task { isFocused = true }
            }
            .task(id: model.focusRequest) {
                // It is the first field here, but nobody has asked for it yet.
                let asked = model.settingsFocus
                await Keyboard.settle {
                    guard model.settingsText.isEmpty, model.settingsFocus == asked else { return true }
                    if isFocused { isFocused = false }
                    return false
                }
            }
            // A shortcut that still waits for its keys would swallow what is typed here.
            .onChange(of: isFocused) { if isFocused { model.stopRecordingShortcut() } }
    }
}

private struct SettingsResults: View {
    let model: AppModel
    let languages: [Locale]

    var body: some View {
        if let found = model.settingsFound?.now(in: model) {
            if found.isEmpty { EmptyNote(title: "Nothing found", text: "Try another word, such as “\(SettingsList.example)”.") }
            else { SettingsView(model: model, languages: languages, found: found) }
        }
    }
}

// MARK: What is shown of a section

/// The settings of one section that fit what was typed.
struct FoundPart: Equatable {
    let title: String, ranks: [String: Int]
    /// How many settings a feature that is off would bring.
    var offers: [Feature: Int] = [:]
}

/// Written out instead of `@Entry`, whose plug-in only comes with Xcode.
extension EnvironmentValues {
    private enum FoundKey: EnvironmentKey { static let defaultValue: FoundPart? = nil }
    /// Nil on the whole page, and inside of a setting that is shown.
    var foundPart: FoundPart? {
        get { self[FoundKey.self] }
        set { self[FoundKey.self] = newValue }
    }
}

extension ContainerValues {
    private enum RankKey: ContainerValueKey { static let defaultValue: Int? = nil }
    /// How well a setting fits. Nil for what doesn't say which setting it is.
    var settingRank: Int? {
        get { self[RankKey.self] }
        set { self[RankKey.self] = newValue }
    }
}

/// Settings below each other. While somebody searches, the best one is first, and without any there is no title either.
struct SettingStack<Content: View>: View {
    var title: String?
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content
    @Environment(\.foundPart) private var part

    var body: some View {
        if let part {
            Group(subviews: content) { rows in
                let shown = sorted(rows, in: part)
                if !shown.isEmpty {
                    VStack(alignment: .leading, spacing: spacing) {
                        heading
                        ForEach(shown) { $0 }
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: spacing) {
                heading
                content
            }
        }
    }

    @ViewBuilder private var heading: some View {
        if let title { Text(title).font(.system(size: 14.5, weight: .semibold, design: .rounded)).accessibilityAddTraits(.isHeader) }
    }

    private func sorted(_ rows: SubviewsCollection, in part: FoundPart) -> [Subview] {
        let ranked = rows.compactMap { row in row.containerValues.settingRank.map { (rank: $0, row: row) } }
        if ranked.count < rows.count { SettingsList.drawn?(part.title, nil, nil) }
        // Rows that fit equally well keep the order of the page.
        return ranked.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element.row)
    }
}

extension View {
    /// Says which entry of `SettingsList` something belongs to that isn't a row with that title. With several titles it is what
    /// surrounds them, and each of them still decides for itself.
    func setting(_ titles: String...) -> some View { setting(titles) }
    func setting(_ titles: [String]) -> some View { modifier(BelongsToSetting(titles: titles)) }

    /// Words about a whole section. They come with whatever is found there.
    func aboutSettings() -> some View { containerValue(\.settingRank, -1) }
}

private struct BelongsToSetting: ViewModifier {
    let titles: [String]
    @Environment(\.foundPart) private var part

    func body(content: Content) -> some View {
        if let part {
            let _ = titles.count == 1 ? SettingsList.drawn?(part.title, titles[0], nil) : nil
            if let rank = titles.compactMap({ part.ranks[$0] }).min() {
                content.environment(\.foundPart, titles.count == 1 ? nil : part).containerValue(\.settingRank, rank)
            }
        } else { content }
    }
}
