import VersoCore

/// Each feature owns one page. An assistant also needs a tool installed on this Mac.
enum Feature: String, CaseIterable, Identifiable {
    case ideas, tasks, reminders, calendar, watch, notebook, done, ask
    var id: Self { self }
    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .ideas: "lightbulb"
        case .tasks: "rectangle.3.group"
        case .reminders: "bell"
        case .calendar: "calendar"
        case .watch: "eye"
        case .notebook: "book.closed"
        case .done: "checkmark.circle"
        case .ask: "bubble.left"
        }
    }

    var detail: String {
        switch self {
        case .ideas: "Jot down thoughts and record voice notes."
        case .tasks: "Organise work on a board."
        case .reminders: "Get a nudge when something is due."
        case .calendar: "Plan events and remember birthdays."
        case .watch: "Check for changes and get alerts."
        case .notebook: "Keep books, pins and optional copy history."
        case .done: "Look back at what you finished."
        case .ask: "Chat with assistants installed on this Mac."
        }
    }

    static func off(saved: [String]?, hidden: [String], asked: Bool) -> Set<Feature> {
        if let saved {
            let off = Set(saved.compactMap(Feature.init))
            return off.count == allCases.count ? off.subtracting([.done]) : off
        }
        // Hiding a page never stopped a service. In particular calendar.page only hid the editor.
        var off = Set(hidden.compactMap(Feature.init)).intersection([.ideas, .tasks, .done, .ask])
        if !asked { off.insert(.ask) }
        return off
    }
}

extension InboxEvent {
    var feature: Feature {
        switch type {
        case .idea: .ideas
        case .task: .tasks
        case .remind: .reminders
        case .connect, .notify: .watch
        }
    }
}

extension Preferences.Unanswered {
    var feature: Feature? {
        if reminder != nil { return .reminders }
        if alert != nil { return .watch }
        if answer != nil { return .ask }
        if mention != nil || warning == .calendars { return .calendar }
        return nil
    }
}

extension SpeechNote {
    var feature: Feature? {
        if !reminders.isEmpty { return .reminders }
        if !alerts.isEmpty { return .watch }
        if answer != nil { return .ask }
        if !mentions.isEmpty || warning == .calendars { return .calendar }
        return owner
    }
}

extension AppModel.CaptureKind {
    var feature: Feature {
        switch self {
        case .idea: .ideas
        case .task: .tasks
        case .reminder: .reminders
        case .event: .calendar
        case .ask: .ask
        }
    }
}

extension AppModel {
    var hasPlans: Bool { prefs.isOn(.tasks) || prefs.isOn(.reminders) }
    var wrapQuestion: String { prefs.isOn(.tasks) ? "Ask me to close out my tasks" : "Ask about open reminders" }
    var usesWorkHours: Bool { prefs.isOn(.calendar) || prefs.isOn(.watch) || hasPlans && prefs.wrapsUp }
    var hoursSection: String { prefs.isOn(.calendar) ? "Calendars" : "Work hours and days off" }
    var hasAlerts: Bool { prefs.isOn(.watch) || prefs.isOn(.reminders) }
    var hasPhoneNews: Bool { hasAlerts || prefs.isOn(.calendar) || ask.isAvailable }

    func uses(_ action: Shortcut.Action) -> Bool {
        switch action {
        case .voice: prefs.isOn(.ideas)
        case .capture: !captureKinds.isEmpty
        case .ask: ask.isAvailable
        case .clipboard: prefs.isOn(.notebook)
        case .doing: prefs.isOn(.tasks) || prefs.isOn(.reminders) || prefs.isOn(.ideas)
        case .panel: true
        }
    }

    func isLast(_ feature: Feature) -> Bool { tabs == [feature] }

    func reasonToKeep(_ feature: Feature) -> String? {
        if isLast(feature) { return "Keep at least one page on." }
        guard feature == .calendar, prefs.isOn(.calendar) else { return nil }
        if events.isNotice(toast?.id) { return "Undo or wait for the deletion to finish." }
        if events.unfinished { return "Save or discard your event changes first." }
        if events.busy || events.edit?.dirty == true { return "Wait for your event to finish saving." }
        return nil
    }

    func choose(_ feature: Feature, on: Bool) {
        guard on || reasonToKeep(feature) == nil else { return }
        if !on, consequence(feature) != nil { confirming = feature }
        else { setFeature(feature, on: on) }
    }

    func consequence(_ feature: Feature) -> String? {
        switch feature {
        case .reminders where !store.reminders.isEmpty:
            let count = store.reminders.count
            return count == 1 ? "1 reminder won’t ring" : "\(count) reminders won’t ring"
        case .watch:
            let count = store.watches.count { !$0.paused }
            if count > 0 { return count == 1 ? "1 watch stops" : "\(count) watches stop" }
            if hasWatchDraft { return "Watch edits stay here until you quit" }
        case .ask where ask.isAnswering: return "Verso stops waiting for answers"
        case .ideas where voice.isRecording: return "Recording stops and is saved"
        default: break
        }
        if captureKind.feature == feature && !captureDraft.isEmpty { return "Your draft will be saved" }
        let writing = switch feature {
        case .ideas: !ideaDraft.isEmpty
        case .tasks: !issueDraft.isEmpty || (Array(noteDrafts.values) + Array(stepDrafts.values)).contains { !$0.isEmpty }
        case .reminders: !reminderDraft.isEmpty
        case .calendar: !events.line.isEmpty
        case .ask: ask.drafts.values.contains { !$0.isEmpty }
        case .notebook: notebook.hasUnsavedEdit
        default: false
        }
        return writing || (tab == feature && !unsaved.isEmpty) ? "Your draft will be saved" : nil
    }

    func setFeature(_ feature: Feature, on: Bool) {
        confirming = nil
        guard prefs.isOn(feature) != on, on || reasonToKeep(feature) == nil else { return }
        if !on {
            flush()
            guard unsaved.isEmpty, saveDrafts() else { return }
            if feature == .calendar, events.busy {
                store.problem = "Finish saving your event before turning off Calendar."
                return
            }
        }
        guard prefs.setFeature(feature, on: on) else { return }
        switch feature {
        case .watch:
            if !on { pins?.sleep() }
            engine.setChecking(on)
        case .ideas where !on:
            player.stop()
            voice.pause()
        case .ask:
            if on { ask.lookAround() } else { ask.leave() }
        case .notebook where !on: notebook.stop()
        case .calendar where !on: calendars.stop()
        default: break
        }
        if !usesWorkHours { daysOff.cancel() }
        if !tabs.contains(tab) { tab = tabs.first ?? .done }
        if let recordingShortcut, !uses(recordingShortcut) { stopRecordingShortcut() }
        actions.featureChanged(feature, on)
    }

    func saved(_ feature: Feature) {
        if !prefs.isOn(feature) { actions.savedWhileOff(feature) }
    }
}
