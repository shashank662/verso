import SwiftUI
import VersoCore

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
            HStack {
                Button("Back") { back() }.buttonStyle(QuietButtonStyle())
                Spacer()
                if edit.saving { ProgressView().controlSize(.small) }
                if original.editable, edit.dirty {
                    if edit.asks || edit.failure != nil { Button("Discard") { discarding = true }.buttonStyle(QuietButtonStyle())
                        .confirmationDialog("Discard your changes?", isPresented: $discarding) {
                            Button("Discard changes", role: .destructive) { book.discard(edit) }
                        } }
                    if case .changed = edit.failure { EmptyView() }
                    else if original.series { scope("Save") { save($0) } }
                    else { Button("Save") { save(.one) }.buttonStyle(QuietButtonStyle()) }
                } else if original.editable {
                    if original.series { scope("Delete") { remove($0) } }
                    else {
                        Button("Delete") { if original.guests { deleting = true } else { remove(.one) } }
                            .buttonStyle(QuietButtonStyle(tint: Theme.late))
                            .confirmationDialog("Calendar will notify guests.", isPresented: $deleting) {
                                Button("Delete event", role: .destructive) { remove(.one) }
                            }
                    }
                }
            }.disabled(edit.saving)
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
        Menu(title) {
            Button("Only this one") { action(.one) }
            Button("This and all that follow") { action(.following) }
        }
        .fixedSize()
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
        HStack {
            Toggle("All day", isOn: Binding(get: { fields.allDay }, set: { yes in book.update(edit) { $0.setAllDay(yes, in: cal) } }))
            Spacer()
            EventMenu(model: model, selected: book.writable.first { $0.id == fields.calendar }) { id in book.update(edit) { $0.calendar = id } }
                .frame(width: 110)
        }
        date("From", true)
        date("Until", false)
        HStack {
            Picker("Repeat", selection: binding(\.repeats)) {
                ForEach(EventRepeat.allCases.filter { $0 != .other || original.fields.repeats == .other }, id: \.self) { Text($0.rawValue) }
            }.disabled(original.fields.repeats == .other)
            Picker("Alert", selection: binding(\.alert)) {
                ForEach(EventAlert.allCases.filter { $0 != .other || original.fields.alert == .other }, id: \.self) { Text($0.title) }
            }.disabled(original.fields.alert == .other)
        }.controlSize(.small)
        field("Place", \.place)
        HStack {
            field("Link", \.link)
            if let url = fields.webLink { Button("Open link") { model.browse(url) }.buttonStyle(QuietButtonStyle()) }
        }
        field("Notes", \.notes)
    }

    private func binding<T>(_ key: WritableKeyPath<EventFields, T>) -> Binding<T> {
        Binding(get: { fields[keyPath: key] }, set: { value in book.update(edit) { $0[keyPath: key] = value } })
    }

    private func date(_ label: String, _ start: Bool) -> some View {
        let value = Binding(get: { start ? fields.start : fields.end }, set: { date in
            book.update(edit) { f in
                if start { f.move(to: date, in: cal) }
                else if f.allDay { f.end = max(f.start, cal.startOfDay(for: date)) }
                else { f.end = max(f.start + 60, date) }
            }
        })
        return HStack {
            Text(label)
            Spacer()
            DatePicker(label, selection: value, displayedComponents: fields.allDay ? [.date] : [.date, .hourAndMinute])
                .datePickerStyle(.field).labelsHidden()
        }
    }

    private func field(_ prompt: String, _ key: WritableKeyPath<EventFields, String>) -> some View {
        AutosavingText(key: "event-\(edit.id)-\(prompt)", prompt: prompt, value: fields[keyPath: key], model: model,
                       allowsEmpty: key != \.title, font: key == \.title ? Theme.title : Theme.body, lines: key == \.notes ? 2...12 : 1...3) { value in
            book.update(edit) { $0[keyPath: key] = value }
            return true
        }
        .padding(8).background(Theme.raised, in: .rect(cornerRadius: 8))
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
