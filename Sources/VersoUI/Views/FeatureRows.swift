import SwiftUI

/// Setup and Settings write the same choices immediately. Only Settings needs room to order them.
struct FeatureRows: View {
    let model: AppModel
    var setup = false
    private var height: CGFloat { model.confirming == nil ? 34 : 31 }
    @State private var held: Feature?
    @State private var distance: CGFloat = 0
    @Environment(\.foundPart) private var part

    var body: some View {
        if setup {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 22), GridItem(.flexible())], spacing: 12) {
                ForEach(model.tabOrder) { feature in
                    HStack(spacing: 6) {
                        symbol(feature)
                        Text(feature.title).font(Theme.body)
                        Spacer(minLength: 0)
                        toggle(feature)
                    }.frame(minHeight: 28)
                }
            }
            Text(model.tabOrder.compactMap { model.reasonToKeep($0) }.first ?? "Change these any time in Settings. Copy history starts off.")
                .font(Theme.small).foregroundStyle(Theme.ink2).padding(.top, 8)
        } else {
            SettingStack(spacing: 0) {
                ForEach(model.tabOrder) { feature in row(feature).setting(feature.title) }
            }
        }
    }

    private func symbol(_ feature: Feature) -> some View {
        Image(systemName: feature.symbol).font(Theme.body)
            .foregroundStyle(model.prefs.isOn(feature) ? model.accent.color : Theme.ink3)
            .frame(width: 18).accessibilityHidden(true)
    }

    private func detail(_ feature: Feature) -> String {
        if let reason = model.reasonToKeep(feature) { return reason }
        // Somebody looks for a setting that comes with this page.
        if !model.prefs.isOn(feature), let count = part?.offers[feature] {
            return "Off. Turn on to see \(count) \(count == 1 ? "setting" : "settings")."
        }
        if feature == .ask, model.prefs.isOn(.ask), model.ask.assistants.isEmpty { return "Install an assistant to see this tab." }
        return feature.detail
    }

    private func toggle(_ feature: Feature) -> some View {
        Toggle(feature.title, isOn: Binding { model.prefs.isOn(feature) } set: { model.choose(feature, on: $0) })
            .labelsHidden().toggleStyle(SwitchStyle())
            .disabled(model.reasonToKeep(feature) != nil)
            .help(detail(feature))
            .accessibilityHint(detail(feature))
    }

    private func row(_ feature: Feature) -> some View {
        let dragging = held == feature
        return HStack(spacing: 7) {
            // Among the results of a search nobody sees what a row would change places with.
            if part == nil { handle(feature) } else { about(feature).accessibilityElement(children: .combine) }
            toggle(feature)
        }
        .background { if dragging { RoundedRectangle(cornerRadius: 8).fill(Theme.raised) } }
        .offset(y: dragging ? distance : 0)
        .zIndex(dragging ? 1 : 0)
    }

    private func about(_ feature: Feature) -> some View {
        HStack(spacing: 7) {
            symbol(feature)
            Text(feature.title).font(Theme.strong).frame(width: 76, alignment: .leading)
            Text(detail(feature))
                .font(Theme.small).foregroundStyle(Theme.ink2).lineLimit(1).minimumScaleFactor(0.9)
            Spacer(minLength: 0)
        }
        .frame(height: height).contentShape(.rect)
    }

    /// The same, to take hold of.
    private func handle(_ feature: Feature) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "line.3.horizontal").font(Theme.small).foregroundStyle(Theme.ink3)
            about(feature)
        }
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { held = feature; distance = $0.translation.height }
            .onEnded { value in
                move(feature, Int((value.translation.height / height).rounded()))
                held = nil
                distance = 0
            })
        .help("Drag to reorder, or use the up and down arrows")
        .focusable()
        .onKeyPress(.upArrow) { move(feature, -1); return .handled }
        .onKeyPress(.downArrow) { move(feature, 1); return .handled }
        .contextMenu {
            Button("Move up") { move(feature, -1) }.disabled(model.tabOrder.first == feature)
            Button("Move down") { move(feature, 1) }.disabled(model.tabOrder.last == feature)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Move up") { move(feature, -1) }
        .accessibilityAction(named: "Move down") { move(feature, 1) }
    }

    private func move(_ feature: Feature, _ steps: Int) {
        var order = model.tabOrder
        guard let index = order.firstIndex(of: feature) else { return }
        order.remove(at: index)
        order.insert(feature, at: min(order.count, max(0, index + steps)))
        model.arrange(order)
    }
}

struct FeatureConfirmation: View {
    let model: AppModel
    var body: some View {
        if let feature = model.confirming {
            HStack(spacing: 6) {
                Text(model.consequence(feature) ?? "Turn off \(feature.title)?")
                    .font(Theme.small).lineLimit(1).minimumScaleFactor(0.9)
                Spacer(minLength: 0)
                Button("Keep") { model.confirming = nil }.buttonStyle(QuietButtonStyle())
                Button("Turn off") { model.setFeature(feature, on: false) }.buttonStyle(QuietButtonStyle(tint: Theme.late))
            }
            .padding(.horizontal, Theme.gutter).padding(.vertical, 5)
            .background(Theme.raised)
        }
    }
}
