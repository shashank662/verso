import VersoCore
import SwiftUI

/// Shows what was understood while typing, before anything is saved.
struct ParsedPreview: View {
    let parsed: QuickParse.Parsed
    var isTask = false
    let model: AppModel
    var event: QuickParse.Event?

    private func when(_ start: Due) -> String {
        let cal = model.calendar
        let first = start.label(now: model.now, calendar: cal)
        guard let event else { return first }
        let day = start.isLate(at: model.now, calendar: cal) ? start.fixedLabel(now: model.now, calendar: cal) : first
        let end = event.end, same = start.startOfDay(calendar: cal) == end.startOfDay(calendar: cal)
        if same && !start.hasTime { return day + " · All day" }
        let last = same ? Due.clock(end.date(calendar: cal), calendar: cal) : end.fixedLabel(now: model.now, calendar: cal)
        return day + " – " + last + (start.hasTime ? "" : " · All day")
    }

    var body: some View {
        FlowLayout(spacing: 6) {
            if let due = parsed.due {
                tag("calendar", when(due))
                if parsed.repeats != .never { tag("repeat", parsed.repeats.label) }
            } else if !isTask { Text("No date. Add one like “tomorrow at 6” or “every monday”.").foregroundStyle(Theme.ink2) }
            if let event, !event.place.isEmpty { tag("mappin", event.place.cut(to: 32)).lineLimit(1) }
            if isTask, parsed.kind != .task { tag(parsed.kind.symbol, parsed.kind.label) }
            if isTask, parsed.priority != .medium { tag(parsed.priority.symbol, parsed.priority.label) }
            ForEach(parsed.labels, id: \.self) { LabelChip(label: $0) }
            if !parsed.person.isEmpty { LabelChip(label: parsed.person, sign: "@") }
        }
        .font(Theme.small)
        .padding(.horizontal, 4)
    }

    private func tag(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 4) { Image(systemName: symbol); Text(text) }
            .font(Theme.smallStrong).foregroundStyle(model.accent.color)
            .padding(.horizontal, 7).frame(height: 20).background(model.accent.color.opacity(Contrast.labelTint), in: .rect(cornerRadius: 5))
    }
}

struct WrapUpTime: View {
    let name: String
    /// After midnight.
    @Binding var minutes: Int
    let calendar: Calendar
    var body: some View {
        DatePicker(name, selection: Binding { WrapUp.start(on: .now, minutes: minutes, calendar: calendar) } set: { minutes = calendar.component(.hour, from: $0) * 60 + calendar.component(.minute, from: $0) }, displayedComponents: .hourAndMinute)
            .labelsHidden().datePickerStyle(.field).fixedSize()
    }
}

/// Picks a day, and a time only if wanted.
struct DueEditor: View {
    let due: Due?
    let calendar: Calendar
    let save: (Due?) -> Void

    var body: some View {
        let today = Due(.now, hasTime: false, calendar: calendar)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                quick("Today", today)
                quick("Tomorrow", today.adding(days: 1, calendar: calendar))
                quick("In a week", today.adding(days: 7, calendar: calendar))
                FilterChip(title: "None", isOn: due == nil) { save(nil) }
            }
            DatePicker("Day", selection: Binding { (due ?? today).startOfDay(calendar: calendar) } set: { date in
                var new = Due(date, hasTime: false, calendar: calendar)
                new.minutes = due?.minutes
                save(new)
            }, displayedComponents: .date)
            .datePickerStyle(.graphical).labelsHidden()
            HStack {
                Toggle("At a time", isOn: Binding { due?.hasTime ?? false } set: { isOn in
                    var new = due ?? today
                    new.minutes = isOn ? Self.nextHalfHour(calendar) : nil
                    save(new)
                })
                .toggleStyle(SwitchStyle())
                Spacer()
                if let due, due.hasTime {
                    DatePicker("Time", selection: Binding { due.date(calendar: calendar) } set: { date in
                        var new = due
                        new.minutes = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
                        save(new)
                    }, displayedComponents: .hourAndMinute)
                    .labelsHidden().datePickerStyle(.field)
                }
            }
            .font(Theme.body)
        }
        .environment(\.calendar, calendar)
        .padding(14).frame(width: 300)
    }

    private func quick(_ title: String, _ day: Due) -> some View {
        let isOn = due.map { ($0.year, $0.month, $0.day) == (day.year, day.month, day.day) } ?? false
        return FilterChip(title: title, isOn: isOn) { var new = day; new.minutes = due?.minutes; save(new) }
    }

    /// A sensible time to start from: the next half hour, but not in the middle of the night.
    private static func nextHalfHour(_ calendar: Calendar) -> Int {
        let minutes = calendar.component(.hour, from: .now) * 60 + calendar.component(.minute, from: .now)
        let next = (minutes / 30 + 1) * 30
        return (8 * 60..<23 * 60).contains(next) ? next : Due.defaultMinutes
    }
}

/// The due date as a button that opens the editor.
struct DueButton: View {
    let due: Due?
    let model: AppModel
    var prompt = "Add a date"
    let save: (Due?) -> Void
    @State private var isOpen = false
    var body: some View {
        Button { isOpen = true } label: {
            HStack(spacing: 5) { Image(systemName: "calendar"); Text(due?.label(now: model.now, calendar: model.calendar) ?? prompt) }
        }
        .buttonStyle(QuietButtonStyle(tint: due?.isLate(at: model.now, calendar: model.calendar) == true ? Theme.late : due == nil ? Theme.ink2 : Theme.ink))
        .popover(isPresented: $isOpen, arrowEdge: .bottom) { DueEditor(due: due, calendar: model.calendar, save: save) }
    }
}

struct RepeatMenu: View {
    let due: Due
    let repeats: Repeat
    let save: (Repeat) -> Void
    var body: some View {
        let selected = repeats.starting(on: due)
        let choices: [Repeat] = [.never, .daily, .weekdays, .weekly, .monthly(day: due.day), .yearly(month: due.month, day: due.day)]
        Menu {
            ForEach(choices, id: \.self) { choice in
                Button { if choice != selected { save(choice) } } label: { if choice == selected { Image(systemName: "checkmark") }; Text(choice.label) }
            }
        } label: { HStack(spacing: 5) { Image(systemName: "repeat"); Text(repeats.label) } }
            .menuStyle(.button).buttonStyle(QuietButtonStyle(tint: repeats == .never ? Theme.ink2 : Theme.ink)).menuIndicator(.hidden).fixedSize()
    }
}
