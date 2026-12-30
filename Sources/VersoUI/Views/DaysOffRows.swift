import SwiftUI
import VersoCore

struct DaysOffRows: View {
    static let settings = ["Days off", "greytHR", "Pause work watches on days off"]
    let model: AppModel
    private enum Input { case title, company }
    @FocusState private var focused: Input?
    @State private var count = 2

    var body: some View {
        @Bindable var prefs = model.prefs
        let desk = model.daysOff
        let today = Due(model.now, hasTime: false, calendar: model.calendar)
        let days = prefs.calendarChoices.daysOff.filter { $0.last >= today }.sorted { ($0.first, $0.title) < ($1.first, $1.title) }
        SettingStack(spacing: 5) {
            SettingRow(title: "Days off") {
                if days.count > count { Button("Show more") { count += 8 }.accessibilityLabel("Show more days") }
                else if count > 2 { Button("Show less") { count = 2 } }
                if desk.day == nil {
                    Button("Add…") { desk.day = .init(model.now) }.accessibilityLabel("Add a day off")
                }
            }
            if let day = desk.day { editor(day, today: today).setting("Days off") }
            ForEach(days.prefix(count), id: \.self) { day in
                HStack(spacing: 6) {
                    Text(when(day)).font(Theme.smallStrong).fixedSize()
                    Text(day.title).font(Theme.body).lineLimit(1).help(day.title)
                    Spacer(minLength: 0)
                    Text(day.source == .typed ? "By hand" : day.source == .calendar ? "Calendar" : "greytHR")
                        .font(Theme.small).foregroundStyle(Theme.ink2).fixedSize()
                    if day.source != .greytHR {
                        IconButton(symbol: "xmark", name: "Remove \(day.title), \(when(day))") { if RowClick.accepts() { model.calendars.remove(day) } }
                    }
                }
                .setting("Days off")
            }
            portal.setting("greytHR")
            let label = "Pause work watches on days off"
            SettingRow(title: label) {
                Toggle(label, isOn: $prefs.calendarChoices.restsOnDaysOff).labelsHidden().toggleStyle(SwitchStyle())
            }
        }
        .buttonStyle(QuietButtonStyle())
    }

    @ViewBuilder private var portal: some View {
        @Bindable var desk = model.daysOff
        if desk.editing && !desk.connected {
            field("Company address", text: $desk.input, input: .company).disabled(desk.busy)
                .onSubmit { if desk.valid && !desk.busy { connect() } }
            HStack {
                Text("Company name or its greytHR address").font(Theme.small).foregroundStyle(Theme.ink2)
                Spacer()
                if !desk.busy {
                    Button("Cancel") { desk.editing = false }
                    Button("Sign in") { connect() }.disabled(!desk.valid)
                }
            }
            if !desk.valid && !desk.input.isEmpty {
                Text("Enter only the company name, or the address up to the end of the domain, such as https://yourcompany.greythr.com.").font(Theme.small).foregroundStyle(Theme.late).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            SettingRow(title: "greytHR", note: desk.status(at: model.now)) {
                if desk.connected {
                    Button(desk.expired ? "Sign in" : "Reconnect…") { connect() }.disabled(desk.busy)
                    Button("Disconnect") { desk.disconnect() }.disabled(desk.busy)
                } else {
                    Button("Connect…") { desk.editing = true }.accessibilityLabel("Connect greytHR")
                }
            }
            .padding(.top, 4)
        }
        if desk.editing && !desk.connected && !desk.message.isEmpty { Text(desk.message).font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true) }
        if !desk.shape.isEmpty { Button("Copy what I saw") { model.copy(desk.shape) } }
    }

    private func field(_ prompt: String, text: Binding<String>, input: Input) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9)
        return Field(prompt, text: text).textFieldStyle(.plain).focused($focused, equals: input)
            .padding(.horizontal, 11).padding(.vertical, 8)
            .background(Theme.raised, in: shape)
            .overlay(Outline(shape: shape, color: focused == input ? model.accent.color : Theme.line, width: focused == input ? 1.5 : 1))
    }

    private func connect() {
        model.isChoosing = true
        model.daysOff.connect()
        Task {
            await model.daysOff.finished()
            model.isChoosing = false
        }
    }

    private func when(_ day: DayOff) -> String {
        let format = Date.FormatStyle(calendar: model.calendar, timeZone: model.calendar.timeZone).day().month(.abbreviated)
        let start = day.first.date(calendar: model.calendar).formatted(format)
        if day.first != day.last { return start + " – " + day.last.date(calendar: model.calendar).formatted(format) }
        return day.part == .whole ? start : start + " · " + day.part.rawValue
    }

    private func editor(_ draft: DayOffDesk.Draft, today: Due) -> some View {
        // SwiftUI can read the fields once more while the saved or cancelled form disappears.
        @Bindable var draft = draft
        let first = draft.first, last = draft.last
        let start = Due(first, hasTime: false, calendar: model.calendar), end = Due(last, hasTime: false, calendar: model.calendar)
        let day = DayOff(start, through: end, title: draft.title, part: start == end ? draft.part : .whole)
        let valid = day != nil && end >= today && end >= start
        func save() {
            if valid, let day, model.calendars.add(day) { model.daysOff.day = nil }
        }
        return VStack(alignment: .leading, spacing: 8) {
            field("Name of the day off", text: $draft.title, input: .title).onSubmit(save)
            HStack {
                DatePicker("First day", selection: $draft.first, displayedComponents: .date)
                    .onChange(of: first) { if last < first { draft.last = first } }
                DatePicker("Last day", selection: $draft.last, displayedComponents: .date)
            }.datePickerStyle(.field).font(Theme.small)
            HStack {
                if start == end {
                    Picker("Time off", selection: $draft.part) {
                        ForEach(DayOff.Part.allCases, id: \.self) { Text($0.rawValue) }
                    }.labelsHidden().fixedSize()
                }
                Spacer()
                Button("Cancel") { model.daysOff.day = nil }
                Button("Save day", action: save).disabled(!valid)
            }
            if end < start || end < today {
                Text("Choose a last day on or after today and the first day.").font(Theme.small).foregroundStyle(Theme.late)
            } else if day == nil {
                let isEmpty = draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Text("Give it a name of up to \(DayOff.titleLimit) letters.").font(Theme.small).foregroundStyle(isEmpty ? Theme.ink2 : Theme.late)
            }
        }.padding(10).background(Theme.raised, in: .rect(cornerRadius: 12))
    }
}
