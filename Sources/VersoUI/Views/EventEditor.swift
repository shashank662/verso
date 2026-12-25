import SwiftUI
import VersoCore

struct EventScope: View {
    var onlyFollowing = false
    let action: (EventSpan) -> Void

    var body: some View {
        if !onlyFollowing { Button("Only this one") { if RowClick.accepts() { action(.one) } } }
        Button("This and all that follow") { if RowClick.accepts() { action(.following) } }
    }
}

struct EventEditor: View {
    let model: AppModel
    let edit: EventEdit
    @State private var deleting = false
    @State private var discarding = false
    private var book: EventBook { model.events }
    private var cal: Calendar { model.calendar }
    private var original: Occurrence { edit.original }
    private var fields: EventFields { edit.fields }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                BackButton(key: .cancelAction) { back() }
                Text(Due(fields.start, hasTime: false, calendar: cal).fixedLabel(now: model.now, calendar: cal))
                    .font(Theme.strong).foregroundStyle(Theme.ink2).lineLimit(1)
                Spacer(minLength: 0)
                ZStack { if edit.saving { ProgressView().controlSize(.small) } }.frame(width: 18, height: 18)
                if original.editable, edit.needsDecision {
                    Button("Discard") { discarding = true }.buttonStyle(QuietButtonStyle())
                        .confirmationDialog("Discard your changes?", isPresented: $discarding) {
                            Button("Discard changes", role: .destructive) { book.discard(edit) }
                        }
                    if case .changed = edit.failure { EmptyView() }
                    else if original.series || edit.onlyFollowing { scope("Save") { save($0) } }
                    else { Button("Save") { save(.one) }.buttonStyle(QuietButtonStyle()) }
                } else if original.editable {
                    if original.series { scope("Delete") { remove($0) } }
                    else {
                        IconButton(symbol: "trash", name: "Delete event") {
                            guard RowClick.accepts() else { return }
                            if original.guests { deleting = true } else { remove(.one) }
                        }
                        .disabled(edit.dirty)
                        .confirmationDialog("Calendar will notify guests.", isPresented: $deleting) {
                            Button("Delete event", role: .destructive) { if RowClick.accepts() { remove(.one) } }
                        }
                    }
                }
            }
            .frame(height: 28).disabled(edit.saving)
            if original.guests && original.editable {
                Text("Calendar will notify guests when you save or delete.").font(Theme.smallStrong).foregroundStyle(Theme.warn)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    if case .changed(let current) = edit.failure {
                        Text("Your changes are below. Nothing was overwritten.").font(Theme.smallStrong)
                        if let current, model.eventPrivacy.searchable.contains(current.account) {
                            Text("In Calendar now").font(Theme.smallStrong).foregroundStyle(model.accent.color)
                            details(current)
                            if current.editable, current.id == original.id {
                                Button("Review my changes on this version") {
                                    model.flush()
                                    edit.review(current)
                                }.buttonStyle(QuietButtonStyle())
                            }
                            Divider()
                        }
                    }
                    if original.editable { form }
                    else {
                        if let from = original.invitation { Text("Invited by \(from)").font(Theme.smallStrong) }
                        else { Text(original.shortened ? "Open in Calendar to see the full text." : "Read only").font(Theme.small) }
                        details(original)
                    }
                    Button("Open in Calendar") { openCalendar() }.buttonStyle(QuietButtonStyle())
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 32)
            }
        }
        .environment(\.calendar, cal).environment(\.timeZone, cal.timeZone)
    }

    private func scope(_ title: String, action: @escaping (EventSpan) -> Void) -> some View {
        Menu {
            EventScope(onlyFollowing: edit.onlyFollowing, action: action)
        } label: { HStack(spacing: 5) { Text(title); Image(systemName: "chevron.down") } }
        .menuStyle(.button).buttonStyle(QuietButtonStyle()).menuIndicator(.hidden).fixedSize()
    }

    private func save(_ span: EventSpan) {
        model.flush()
        book.save(edit, span: span)
    }

    private func remove(_ span: EventSpan) {
        model.flush()
        guard !edit.dirty, !edit.saving else { return }
        book.delete(original, span: span, model: model)
    }

    private func back() {
        model.flush()
        if !edit.dirty && !edit.saving { book.edit = nil }
        else if edit.asks || edit.failure != nil { model.say("Save or discard your changes first.") }
        else {
            Task {
                if await book.finishEdit(edit), book.edit === edit { book.edit = nil }
            }
        }
    }

    private func details(_ event: Occurrence) -> some View {
        let f = event.fields
        return VStack(alignment: .leading, spacing: 6) {
            Text(f.title.rowPreview).font(Theme.title)
            Text(Due(f.start, hasTime: !f.allDay, calendar: cal).fixedLabel(now: model.now, calendar: cal) + " – " +
                 Due(f.end, hasTime: !f.allDay, calendar: cal).fixedLabel(now: model.now, calendar: cal))
            if !f.place.isEmpty { Text(f.place.rowPreview) }
            if let url = f.webLink { Button("Open link") { model.browse(url) }.buttonStyle(QuietButtonStyle()) }
            if !f.notes.isEmpty { Text(f.notes.rowPreview).textSelection(.enabled) }
            if f.repeats != .never { Text(f.repeats.rawValue) }
            if f.alert != .none { Text(f.alert.title) }
        }
    }

    @ViewBuilder private var form: some View {
        field("Title", \.title)
        HStack(spacing: 12) {
            EventMenu(model: model, selected: book.writable.first { $0.id == fields.calendar }, isChip: true) { id in book.update(edit) { $0.calendar = id } }
                .frame(maxWidth: 180, alignment: .leading)
            Spacer(minLength: 0)
            Toggle("All day", isOn: Binding(get: { fields.allDay }, set: { yes in
                let next = edit.settingAllDay(yes, in: cal)
                book.update(edit) { $0 = next }
            }))
                .toggleStyle(SwitchStyle())
        }
        FlowLayout(spacing: 6) {
            date("From", true)
            date("Until", false)
            choice("repeat", \.repeats, EventRepeat.allCases, .other, .never, \.rawValue)
            choice("bell", \.alert, EventAlert.allCases, .other, .none, \.title)
        }
        field("Place", \.place)
        HStack {
            field("Link", \.link)
            if let url = fields.webLink { Button("Open link") { model.browse(url) }.buttonStyle(QuietButtonStyle()) }
        }
        field("Notes", \.notes)
    }

    private func choice<T: Hashable>(_ symbol: String, _ key: WritableKeyPath<EventFields, T>, _ choices: [T],
                                     _ other: T, _ none: T, _ title: KeyPath<T, String>) -> some View {
        let selected = fields[keyPath: key]
        return Menu {
            ForEach(choices.filter { $0 != other }, id: \.self) { item in
                Button { book.update(edit) { $0[keyPath: key] = item } } label: {
                    if selected == item { Image(systemName: "checkmark") }
                    Text(item[keyPath: title])
                }
            }
        } label: { HStack(spacing: 5) { Image(systemName: symbol); Text(selected[keyPath: title]) } }
        .menuStyle(.button).buttonStyle(QuietButtonStyle(tint: selected == none ? Theme.ink2 : Theme.ink))
        .menuIndicator(.hidden).fixedSize().disabled(selected == other)
    }

    private func date(_ label: String, _ start: Bool) -> some View {
        let value = Binding(get: { start ? fields.start : fields.end }, set: { date in
            book.update(edit) { f in
                if start { f.move(to: date, in: cal) }
                else if f.allDay { f.end = max(f.start, cal.startOfDay(for: date)) }
                else { f.end = max(f.start + 60, date) }
            }
        })
        return EventDate(label: label, date: value, allDay: fields.allDay, model: model)
    }

    private func field(_ prompt: String, _ key: WritableKeyPath<EventFields, String>) -> some View {
        AutosavingText(key: "event-\(edit.id)-\(prompt)", prompt: prompt, value: fields[keyPath: key], model: model,
                       allowsEmpty: key != \.title, font: key == \.title ? Theme.title : Theme.body, lines: key == \.notes ? 2...12 : 1...3) { value in
            book.update(edit, afterTyping: true) { $0[keyPath: key] = value }
            return true
        }
        .padding(key == \.title ? 0 : 8)
        .background(key == \.title ? .clear : Theme.raised, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(key == \.title ? .clear : Theme.line))
    }

    /// The event URL isn't a public contract. Always target Calendar itself, even if another app claims the scheme.
    private func openCalendar() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") else {
            model.say("Calendar couldn’t be found on this Mac.")
            return
        }
        let id = original.id.item.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        Task {
            do {
                if let id, let url = URL(string: "ical://ekevent/\(id)?method=show&options=more"),
                   (try? await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init())) != nil { return }
                _ = try await NSWorkspace.shared.openApplication(at: app, configuration: .init())
            } catch { model.say("Open Calendar from Applications.") }
        }
    }
}


private struct EventDate: View {
    let label: String
    @Binding var date: Date
    let allDay: Bool
    let model: AppModel
    @State private var showing = false

    var body: some View {
        let due = Due(date, hasTime: !allDay, calendar: model.calendar)
        Button { showing = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "calendar")
                Text(label + " " + due.fixedLabel(now: model.now, calendar: model.calendar))
            }
        }
        .buttonStyle(QuietButtonStyle(tint: Theme.ink))
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            VStack(spacing: 10) {
                DatePicker(label, selection: $date, displayedComponents: .date).labelsHidden().datePickerStyle(.graphical)
                if !allDay { DatePicker(label, selection: $date, displayedComponents: .hourAndMinute).datePickerStyle(.field) }
            }
            .padding(14).frame(width: 300)
        }
    }
}
