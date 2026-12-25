import SwiftUI
import VersoCore

struct DaysOffRows: View {
    let model: AppModel
    @State private var adding = false
    @State private var first = Date.now
    @State private var last = Date.now
    @State private var title = ""
    @State private var part = DayOff.Part.whole
    @State private var count = 2

    var body: some View {
        @Bindable var prefs = model.prefs
        let today = Due(model.now, hasTime: false, calendar: model.calendar)
        let days = prefs.calendarChoices.daysOff.filter { $0.last >= today }.sorted { ($0.first, $0.title) < ($1.first, $1.title) }
        VStack(alignment: .leading, spacing: 8) {
            SettingRow(title: "Days off") {
                if count > 2 { Button("Show less") { count = 2 } }
                if !adding {
                    Button("Add…") { first = .now; last = first; adding = true }.accessibilityLabel("Add a day off")
                }
            }
            if adding { editor }
            ForEach(days.prefix(count), id: \.self) { day in
                HStack(spacing: 6) {
                    Text(when(day)).font(Theme.smallStrong).fixedSize()
                    Text(day.title).font(Theme.body).lineLimit(1).help(day.title)
                    Spacer(minLength: 0)
                    Text(day.source == .typed ? "By hand" : day.source == .calendar ? "Calendar" : "greytHR")
                        .font(Theme.small).foregroundStyle(Theme.ink2).fixedSize()
                    if day.source != .greytHR {
                        IconButton(symbol: "xmark", name: "Remove \(day.title), \(when(day))") { model.calendars.remove(day) }
                    }
                }
            }
            if days.count > count { Button("Show more days") { count += 8 } }
            portal
            let label = "On days off, leave GitLab, GitHub and meeting notes alone"
            SettingRow(title: label) {
                Toggle(label, isOn: $prefs.calendarChoices.restsOnDaysOff).labelsHidden().toggleStyle(SwitchStyle())
            }
        }
        .buttonStyle(QuietButtonStyle())
    }

    @ViewBuilder private var portal: some View {
        @Bindable var desk = model.daysOff
        if desk.editing && !desk.connected {
            TextField("yourcompany", text: $desk.input).textFieldStyle(.roundedBorder)
                .accessibilityLabel("Company address").disabled(desk.busy)
            HStack {
                Text("Company name or full URL").font(Theme.small).foregroundStyle(Theme.ink2)
                Spacer()
                if !desk.busy {
                    Button("Cancel") { desk.editing = false }
                    Button("Sign in") { connect() }.disabled(!desk.valid)
                }
            }
            if !desk.valid && !desk.input.isEmpty {
                Text("Enter the company name or https://yourcompany.greythr.com.").font(Theme.small).foregroundStyle(Theme.late)
            }
        } else {
            SettingRow(title: "greytHR") {
                if desk.connected {
                    Button(desk.expired ? "Sign in again" : "Reconnect…") { connect() }.disabled(desk.busy)
                    Button("Disconnect") { desk.disconnect() }.disabled(desk.busy)
                } else {
                    Button("Connect…") { desk.editing = true }.accessibilityLabel("Connect greytHR")
                }
            }
        }
        if !desk.message.isEmpty { Text(desk.message).font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true) }
        if !desk.shape.isEmpty { Button("Copy what I saw") { model.copy(desk.shape) } }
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

    private var editor: some View {
        let start = Due(first, hasTime: false, calendar: model.calendar), end = Due(last, hasTime: false, calendar: model.calendar)
        let day = DayOff(start, through: end, title: title, part: start == end ? part : .whole)
        return VStack(alignment: .leading, spacing: 8) {
            TextField("Name of the day off", text: $title).textFieldStyle(.roundedBorder)
            HStack {
                DatePicker("First day", selection: $first, displayedComponents: .date)
                    .onChange(of: first) { if last < first { last = first } }
                DatePicker("Last day", selection: $last, displayedComponents: .date)
            }.datePickerStyle(.field).font(Theme.small)
            HStack {
                if start == end {
                    Picker("Time off", selection: $part) {
                        ForEach(DayOff.Part.allCases, id: \.self) { Text($0.rawValue) }
                    }.labelsHidden().fixedSize()
                }
                Spacer()
                Button("Cancel") { adding = false; title = ""; part = .whole }
                Button("Save day") {
                    if let day, model.calendars.add(day) { adding = false; title = ""; part = .whole }
                }.disabled(day == nil || end < Due(model.now, hasTime: false, calendar: model.calendar))
            }
            if end < start || end < Due(model.now, hasTime: false, calendar: model.calendar) {
                Text("Choose a last day on or after today and the first day.").font(Theme.small).foregroundStyle(Theme.late)
            } else if day == nil && !title.isEmpty {
                Text("Give it a name of up to \(DayOff.titleLimit) letters.").font(Theme.small).foregroundStyle(Theme.late)
            }
        }.padding(10).background(Theme.raised, in: .rect(cornerRadius: 12))
    }
}
