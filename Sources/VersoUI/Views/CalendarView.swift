import SwiftUI
import VersoCore

extension AppModel {
    var eventPrivacy: EventBook.Privacy {
        // Observe the panel clock as well as the profile. A pinned panel can cross a shift boundary.
        _ = now
        return events.privacy(at: calendars.clock())
    }

    func eventName(_ calendar: EventCalendar) -> String {
        guard eventPrivacy.hidden.contains(calendar.account) else { return calendar.title.cut(to: 60) }
        let personal = events.writable.filter { eventPrivacy.hidden.contains($0.account) }
        return personal.count > 1 ? "Private \((personal.firstIndex(of: calendar) ?? 0) + 1)" : "Private"
    }

    func connectCalendars() {
        isChoosing = true
        Task {
            await calendars.connect()
            isChoosing = false
        }
    }
}

extension EventCalendar {
    var color: Color { Color(red: red, green: green, blue: blue) }
}

struct EventMenu: View {
    let model: AppModel
    let selected: EventCalendar?
    /// As high as the field beside it, or as the other choices of an event.
    var isChip = false
    let choose: (String) -> Void
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: isChip ? 14 : 12)
        let name = selected.map(model.eventName) ?? "Choose"
        Menu {
            ForEach(model.events.writable) { item in
                Button { choose(item.id) } label: {
                    if selected?.id == item.id { Image(systemName: "checkmark") }
                    Text(model.eventName(item))
                }
            }
        } label: {
            HStack(spacing: 6) {
                Circle().fill(selected?.color ?? Theme.ink3).frame(width: 9, height: 9)
                Text(name).font(isChip ? .system(size: 13, weight: .medium) : Theme.strong).foregroundStyle(Theme.ink).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.ink3)
            }
            .padding(.horizontal, isChip ? 12 : 10).frame(height: isChip ? 28 : 40).background(Theme.raised, in: shape)
            .overlay(shape.strokeBorder(Theme.line)).contentShape(.rect)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .accessibilityLabel("Calendar, \(name)")
    }
}

struct EventComposer: View {
    @Bindable var model: AppModel
    var close: (() -> Void)?
    var body: some View {
        @Bindable var book = model.events
        let quick = close != nil, text = quick ? $model.captureDraft : $book.line
        let preview = text.wrappedValue
        let parsed = !text.wrappedValue.isEmpty && Store.fits(text.wrappedValue) ? QuickParse(now: model.calendars.clock(), calendar: model.calendar).event(text.wrappedValue) : nil
        VStack(alignment: .leading, spacing: 5) {
            if book.destination != nil {
                HStack(spacing: 7) {
                    EventMenu(model: model, selected: book.destination) { book.selected = $0 }.frame(maxWidth: 112)
                    Composer(prompt: "Lunch tomorrow 1pm at Cafe Zoe", shorter: ["Add an event…"], text: text, focusRequest: model.focusRequest) {
                        guard model.store.accepts(text.wrappedValue, as: "event"), text.wrappedValue == preview, let parsed else { return }
                        book.add(parsed, text: preview) { day in
                            guard text.wrappedValue == preview else { return }
                            model.sent(text)
                            if quick { if model.captureKind == .event { close?() } }
                            else { book.day = day; model.say("Event added") }
                        }
                    } trailing: { if book.adding { ProgressView().controlSize(.small) } }
                }
                .disabled(book.adding)
                if let parsed { ParsedPreview(parsed: parsed.preview, model: model, event: parsed) }
            } else if model.calendars.access == .full || model.calendars.access == .addOnly {
                Text("To add events, turn on a writable calendar in Settings.").font(Theme.small).foregroundStyle(Theme.ink2)
            } else { CalendarPermission(model: model) }
        }
        .task(id: quick) { if quick { await model.calendars.checkAccess() } }
    }
}

private struct CalendarPermission: View {
    let model: AppModel
    var body: some View {
        let desk = model.calendars
        VStack(spacing: 10) {
            switch desk.access {
            case .unasked:
                Text("Your calendars on this Mac").font(Theme.title)
                Text("See what’s coming up and add or change events. Calendar keeps everything in sync.")
                Button(desk.isAsking ? "Waiting for you…" : "Connect calendars", action: model.connectCalendars).disabled(desk.isAsking)
            case .managed: Text("Whoever manages this Mac can allow access to calendars.")
            case .refused, .addOnly:
                Text(desk.access == .addOnly ? "You can add events. To see and change them here, choose Full Access under Calendars in System Settings." : "Allow calendar access under Privacy & Security in System Settings.")
                Button("Open System Settings") { SystemSettings.open(.calendars) }
            case .full: EmptyView()
            }
        }
        .buttonStyle(QuietButtonStyle()).multilineTextAlignment(.center).frame(maxWidth: 320).frame(maxWidth: .infinity)
    }
}

struct CalendarView: View {
    let model: AppModel
    @State private var page = EventPage()
    @State private var loading = false
    @State private var count = 14

    var body: some View {
        let book = model.events, desk = model.calendars, privacy = model.eventPrivacy
        let visible = model.isOpen && !model.showsSettings && !model.isSearching && model.tab == .calendar
        VStack(spacing: 9) {
            if desk.access != .full {
                if desk.access == .addOnly { EventComposer(model: model) }
                CalendarPermission(model: model).frame(maxHeight: .infinity)
            } else if let edit = book.edit, privacy.searchable.contains(edit.original.account) {
                EventEditor(model: model, edit: edit).id(edit.id)
            } else {
                EventComposer(model: model)
                if let account = desk.newAccounts.first {
                    HStack(spacing: 7) {
                        Text("\(account.title.cut(to: 60)) is new").font(Theme.small).lineLimit(1)
                        Spacer(minLength: 0)
                        Button("Work") { desk.claim([account], .work) }
                        Button("Personal") { desk.claim([account], .personal) }
                        Button("Off") { desk.claim([account], nil) }
                    }.buttonStyle(QuietButtonStyle())
                }
                if desk.accounts.isEmpty {
                    EmptyNote(title: "No calendars yet", text: "Add an account in System Settings under Internet Accounts.")
                } else {
                    list(visible, privacy)
                }
            }
        }
        .padding(.horizontal, Theme.gutter)
        .task(id: visible) {
            if visible { await desk.checkAccess() }
            else { page = EventPage() }
        }
    }

    private func list(_ visible: Bool, _ privacy: EventBook.Privacy) -> some View {
        let cal = model.calendar, book = model.events
        let today = cal.startOfDay(for: model.now), first = cal.startOfDay(for: book.day ?? today)
        let week = cal.dateInterval(of: .weekOfYear, for: first)?.start ?? first
        let end = cal.date(byAdding: .day, value: count, to: first) ?? first
        let range = DateInterval(start: week, end: end)
        let query = book.request(range, accounts: visible ? privacy.allowed : [])
        let items = page.events.filter { privacy.allowed.contains($0.account) && !book.hidden($0) }
        let days = (0..<count).compactMap { cal.date(byAdding: .day, value: $0, to: first) }
        let grouped = Self.group(items, on: days, calendar: cal)
        return VStack(spacing: 5) {
            if book.canRevealEdit(privacy) || grouped.values.contains(where: { $0.contains { privacy.hidden.contains($0.account) } }) {
                HStack {
                    Text("Private events are hidden during work.").font(Theme.small).foregroundStyle(Theme.ink2)
                    Spacer()
                    Button("Show") { book.revealed = true }.buttonStyle(QuietButtonStyle())
                }
            }
            weekStrip(week, selected: first, today: today, events: items)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if grouped.isEmpty, !loading {
                        Text("Nothing planned for these days.").foregroundStyle(Theme.ink2).frame(maxWidth: .infinity).padding(.vertical, 26)
                    }
                    ForEach(days, id: \.self) { day in
                        if let rows = grouped[day] {
                            Text(heading(day, today)).font(Theme.smallStrong).foregroundStyle(model.accent.color).padding(.top, 7)
                            ForEach(rows) { event in
                                EventRow(model: model, event: event, hidden: privacy.hidden.contains(event.account), day: day)
                            }
                        }
                    }
                    if loading { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
                    if page.incomplete { Text(EventProblem.tooMany.message).font(Theme.small).foregroundStyle(Theme.warn) }
                    Button("Next two weeks") { more(end) }.buttonStyle(QuietButtonStyle()).frame(maxWidth: .infinity).padding(.vertical, 9)
                }.padding(.bottom, 32)
            }
            .id(first)
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.y > 0 && geo.visibleRect.maxY >= geo.contentSize.height - 8
            } action: { _, bottom in if bottom && !loading && !grouped.isEmpty { more(end) } }
        }
        .task(id: query) {
            loading = true
            let next = await book.read(query)
            guard book.accept(query) else { return }
            page = next
            loading = false
        }
    }

    private func more(_ end: Date) {
        if count >= 84 || page.incomplete { go(end) } else { count += 14 }
    }

    private func go(_ date: Date) {
        count = 14
        model.events.day = model.calendar.isDate(date, inSameDayAs: model.now) ? nil : date
    }

    static func group(_ events: [Occurrence], on days: [Date], calendar: Calendar) -> [Date: [Occurrence]] {
        guard let first = days.first, let last = days.last else { return [:] }
        var grouped: [Date: [Occurrence]] = [:]
        for event in events {
            let end = event.fields.until(calendar)
            var day = max(first, calendar.startOfDay(for: event.fields.start))
            while day <= last && (day < end || day == event.fields.start) {
                grouped[day, default: []].append(event)
                guard let next = calendar.date(byAdding: .day, value: 1, to: day), next > day else { break }
                day = next
            }
        }
        return grouped
    }

    private func heading(_ date: Date, _ today: Date) -> String {
        let cal = model.calendar
        let style = Date.FormatStyle(calendar: cal, timeZone: cal.timeZone).weekday(.abbreviated).day().month(.abbreviated)
        let day = date.formatted(cal.isDate(date, equalTo: today, toGranularity: .year) ? style : style.year())
        if date == today { return "Today, " + day }
        if cal.date(byAdding: .day, value: 1, to: today) == date { return "Tomorrow, " + day }
        return day
    }

    private func weekStrip(_ week: Date, selected: Date, today: Date, events: [Occurrence]) -> some View {
        let cal = model.calendar
        let days = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: week) }
        let filled = Self.group(events, on: days, calendar: cal)
        return HStack(spacing: 2) {
            IconButton(symbol: "chevron.left", name: "Previous week", size: 24) { go(cal.date(byAdding: .day, value: -7, to: week) ?? week) }
            ForEach(days, id: \.self) { day in
                Button { go(day) } label: {
                    VStack(spacing: 2) {
                        Text(day.formatted(Date.FormatStyle(calendar: cal, timeZone: cal.timeZone).weekday(.abbreviated))).font(Theme.small).lineLimit(1)
                        Text("\(cal.component(.day, from: day))").font(Theme.strong)
                        Circle().fill(filled[day] == nil ? .clear : model.accent.color).frame(width: 4, height: 4)
                    }
                    .foregroundStyle(day == selected ? model.accent.color : Theme.ink)
                    .frame(maxWidth: .infinity).padding(.vertical, 3).background(day == selected ? model.accent.color.opacity(Contrast.labelTint) : .clear, in: .rect(cornerRadius: 8))
                }
                .buttonStyle(.plain).accessibilityLabel(heading(day, today) + (filled[day] == nil ? "" : ", has events"))
                .accessibilityAddTraits(day == selected ? .isSelected : [])
            }
            IconButton(symbol: "chevron.right", name: "Next week", size: 24) { go(cal.date(byAdding: .day, value: 7, to: week) ?? week) }
            IconButton(symbol: "calendar", name: "Go to today", size: 24) { go(today) }
        }
    }
}

private struct EventRow: View {
    let model: AppModel, event: Occurrence, hidden: Bool, day: Date
    @State private var hovering = false
    @State private var deleting: EventSpan?

    private func remove(_ span: EventSpan) {
        if event.guests { deleting = span }
        else { model.events.delete(event, span: span, model: model) }
    }

    var body: some View {
        let f = event.fields, cal = model.calendar
        let calendar = model.calendars.calendars.first { $0.id == f.calendar }
        let time = f.allDay ? "All day" : f.start < day ? "Ongoing" : Due.clock(f.start, calendar: cal)
        let until = !f.allDay && f.end > f.start && cal.isDate(f.end - 1, inSameDayAs: day) ? Due.clock(f.end, calendar: cal) : ""
        let canDelete = !hidden && event.editable && !event.series && !event.guests
        let title = hidden ? "Private" : f.title.isEmpty ? "Untitled" : f.title.rowPreview
        Button { if !hidden { model.events.open(event) } } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(time).font(Theme.smallStrong)
                    if !until.isEmpty { Text(until).font(Theme.small).foregroundStyle(Theme.ink2) }
                }.monospacedDigit().frame(width: 74, alignment: .leading)
                Circle().fill(hidden ? Theme.ink3 : calendar?.color ?? Theme.ink3).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).lineLimit(1)
                    if !hidden, !f.place.isEmpty { Text(f.place.rowPreview).font(Theme.small).foregroundStyle(Theme.ink2).lineLimit(1) }
                }
                Spacer(minLength: 0)
                if !hidden, event.series { Image(systemName: "repeat").font(Theme.small) }
            }
            .padding(.vertical, 7).padding(.horizontal, 4).padding(.trailing, canDelete ? 28 : 0).contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(hidden)
        .accessibilityLabel(title).accessibilityValue(([time, until] + (hidden ? [] : [calendar?.title ?? "", f.place.rowPreview])).filter { !$0.isEmpty }.joined(separator: ", "))
        .foregroundStyle(f.until(cal) <= model.now ? Theme.ink2 : Theme.ink)
        .background(hovering ? Theme.hover : .clear, in: .rect(cornerRadius: 7))
        .overlay(alignment: .trailing) {
            RowButtons(when: hovering, available: canDelete) {
                IconButton(symbol: "trash", name: "Delete event") { if RowClick.accepts() { remove(.one) } }
            }
            // As far from the edge as in the other lists.
            .padding(.trailing, -6)
        }
        .onHover { hovering = $0 }
        .rowMenu("More for this event", available: !hidden) {
            if !hidden {
                Button("Open") { model.events.open(event) }
                if event.editable {
                    if event.series { Menu("Delete") { EventScope(action: remove) } }
                    else { Button("Delete", role: .destructive) { if RowClick.accepts() { remove(.one) } } }
                }
            }
        }
        .confirmationDialog("Calendar will notify guests.", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { span in
            Button("Delete event", role: .destructive) { if RowClick.accepts() { model.events.delete(event, span: span, model: model) } }
        }
    }
}
