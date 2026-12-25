import VersoCore
import SwiftUI

/// Where birthdays come from, whose calendar is whose, and when Verso may speak up about each.
struct CalendarRows: View {
    let model: AppModel

    var body: some View {
        @Bindable var desk = model.calendars
        VStack(alignment: .leading, spacing: 12) {
            SettingRow(title: "Show the Calendar tab", note: "Add, change and delete events here. Calendar keeps them in sync.") {
                Toggle("Show the Calendar tab", isOn: $desk.showsPage).labelsHidden().toggleStyle(SwitchStyle())
                    .onChange(of: desk.showsPage) { if !desk.showsPage, model.tab == .calendar { model.tab = model.tabs.first ?? .ideas } }
            }
            switch desk.access {
            case .unasked:
                SettingRow(title: "Birthdays and anniversaries", note: "Allow full access to see events and hear about birthdays and anniversaries.") {
                    Button(desk.isAsking ? "Waiting for you…" : "Connect calendars", action: model.connectCalendars).buttonStyle(QuietButtonStyle()).disabled(desk.isAsking)
                }
                AddGoogleAccount()
            case .refused: blocked("Verso isn’t allowed to see your calendars. Switch it on in System Settings, under Calendars.")
            case .addOnly: blocked("Verso may only add events, not read them. Choose Full Access for it in System Settings, under Calendars.")
            case .managed: Hint(text: "This Mac keeps its calendars from apps. Whoever manages it can allow Verso to read them.", isTrouble: true)
            case .full:
                if desk.accounts.isEmpty { Hint(text: "There are no calendars on this Mac yet. Add an account, and they show up here by themselves.") }
                CalendarAccounts(model: model)
                AddGoogleAccount()
            }
            // Private mail waits for the end of work as well, whether or not there are calendars.
            let hasCalendars = desk.access == .full && !desk.accounts.isEmpty
            WorkHours(model: model)
            DaysOffRows(model: model)
            if hasCalendars { HowEarly(model: model) }
        }
        // Somebody may just have been to System Settings. This page outlives the window for a while, so it looks each time that opens.
        .task(id: model.isOpen) { if model.isOpen { await desk.look() } }
    }

    private func blocked(_ text: String) -> some View {
        HStack(spacing: 12) {
            Hint(text: text, isTrouble: true)
            Spacer(minLength: 0)
            Button("Open System Settings") { SystemSettings.open(.calendars) }.buttonStyle(QuietButtonStyle()).fixedSize()
        }
    }
}

private struct Hint: View {
    let text: String
    var isTrouble = false
    var body: some View { Text(text).font(Theme.small).foregroundStyle(isTrouble ? Theme.late : Theme.ink2).fixedSize(horizontal: false, vertical: true) }
}

/// The way to an account that isn't on this Mac yet. It needs nothing around it, so it can be put wherever somebody is getting set up.
struct AddGoogleAccount: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button("Add a Google account…") { SystemSettings.open(.accounts) }.buttonStyle(QuietButtonStyle())
            Hint(text: "You sign in on Google’s own page there. Leave Calendars on, and Contacts too if you want the birthdays from Google Contacts.")
        }
    }
}

/// Every account with its profile. New ones come first, because nothing is said about them until somebody has had a look.
private struct CalendarAccounts: View {
    let model: AppModel

    var body: some View {
        let desk = model.calendars, new = desk.newAccounts
        if new.count > 1 {
            SettingRow(title: "\(new.count) new accounts", note: "Verso says nothing about them until you’ve chosen.") {
                Button("All personal") { desk.claim(new, .personal) }.buttonStyle(QuietButtonStyle())
            }
        }
        ForEach(new + desk.accounts.filter { !new.contains($0) }) { row($0) }
        ForEach(desk.goneAccounts, id: \.id) { gone in
            let name = "“\(gone.choice.title)”" + (gone.choice.owner.map { " (\($0))" } ?? ""), isMaybeBack = new.contains(where: gone.choice.mayBe)
            HStack(spacing: 12) {
                Hint(text: isMaybeBack ? "\(name) from before is gone. If the new one is the same, choose for it, and this goes away." : "\(name) is no longer on this Mac. Add it again, or forget it.")
                Spacer(minLength: 0)
                Button("Forget") { desk.forget(gone.id) }.buttonStyle(QuietButtonStyle()).accessibilityLabel("Forget \(name)")
            }
        }
    }

    private func row(_ account: CalendarAccount) -> some View {
        let desk = model.calendars, choice = model.prefs.calendarChoices.accounts[account.id], inside = account.calendars.joined(separator: ", ")
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(account.title).font(Theme.strong).lineLimit(1)
                if choice == nil { Text("New").font(Theme.smallStrong).foregroundStyle(model.accent.color).padding(.horizontal, 6).background(model.accent.color.opacity(0.13), in: .rect(cornerRadius: 5)) }
                Spacer(minLength: 8)
                ForEach([("Personal", Profile.personal), ("Work", .work), ("Off", nil)] as [(String, Profile?)], id: \.0) { title, profile in
                    FilterChip(title: title, isOn: choice.map { $0.profile == profile } ?? false) { desk.claim([account], profile) }.accessibilityLabel("\(title), \(account.title), \(inside)")
                }
            }
            Text(inside).font(Theme.small).foregroundStyle(Theme.ink2).lineLimit(1)
            if let choice, choice.profile != nil {
                HStack(spacing: 6) {
                    ForEach([("Birthdays and anniversaries", false), ("Everything", true)], id: \.0) { title, everything in
                        FilterChip(title: title, isOn: choice.saysEverything == everything) { model.prefs.calendarChoices.accounts[account.id]?.saysEverything = everything }.accessibilityLabel("\(title), \(account.title), \(inside)")
                    }
                }
            } else if desk.newAccounts == [account] { Hint(text: "Personal or work? Until you choose, Verso says nothing about it.") }
        }
        .padding(12).background(Theme.raised, in: .rect(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line))
    }
}

/// When work is.
private struct WorkHours: View {
    let model: AppModel

    var body: some View {
        @Bindable var prefs = model.prefs
        let calendar = model.calendar, days = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }, choices = prefs.calendarChoices
        SettingRow(title: "Work", note: !choices.hasWork ? "Without any time for it, nothing is said from work calendars." : choices.until < choices.from ? "Until the next day. Personal things wait until it’s over." : "Personal things wait until it’s over. Work ones wait until it starts.") {
            DayTime(name: "Work starts", minutes: $prefs.calendarChoices.from, calendar: calendar)
            Text("to").font(Theme.small).foregroundStyle(Theme.ink2)
            DayTime(name: "Work ends", minutes: $prefs.calendarChoices.until, calendar: calendar)
        }
        HStack(spacing: 5) {
            ForEach(days, id: \.self) { day in
                let isOn = choices.workdays.contains(day)
                FilterChip(title: calendar.veryShortStandaloneWeekdaySymbols[day - 1], isOn: isOn) { if isOn { prefs.calendarChoices.workdays.remove(day) } else { prefs.calendarChoices.workdays.insert(day) } }
                    .accessibilityLabel(calendar.standaloneWeekdaySymbols[day - 1])
            }
        }
    }
}

/// When to speak up about what is in the calendars.
private struct HowEarly: View {
    let model: AppModel

    var body: some View {
        @Bindable var prefs = model.prefs
        let choices = prefs.calendarChoices
        SettingRow(title: "On days off", note: "From when on personal things are said.") { DayTime(name: "Days off start", minutes: $prefs.calendarChoices.free, calendar: model.calendar) }
        VStack(alignment: .leading, spacing: 6) {
            Text("Birthdays and anniversaries").font(Theme.body)
            FlowLayout(spacing: 6) {
                ForEach([(0, "On the day"), (1, "Also the day before"), (7, "Also a week before")], id: \.0) { ahead, title in FilterChip(title: title, isOn: choices.ahead == ahead) { prefs.calendarChoices.ahead = ahead } }
            }
        }
        if choices.accounts.values.contains(where: { $0.profile != nil && $0.saysEverything }) {
            SettingRow(title: "Before an event") {
                ForEach([5, 10, 15, 30], id: \.self) { minutes in FilterChip(title: "\(minutes) min", isOn: choices.lead == minutes) { prefs.calendarChoices.lead = minutes } }
            }
        }
    }

}

private struct DayTime: View {
    let name: String
    /// After midnight.
    @Binding var minutes: Int
    let calendar: Calendar
    var body: some View {
        DatePicker(name, selection: Binding { WrapUp.start(on: .now, minutes: minutes, calendar: calendar) } set: { minutes = calendar.component(.hour, from: $0) * 60 + calendar.component(.minute, from: $0) }, displayedComponents: .hourAndMinute)
            .labelsHidden().datePickerStyle(.field).fixedSize()
    }
}
