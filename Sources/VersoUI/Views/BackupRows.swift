import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VersoCore

/// A code for the drawer at home, with what it is for.
struct CodeCard<Buttons: View>: View {
    let title: String, text: String, name: String, code: RecoveryCode
    let model: AppModel
    @ViewBuilder var buttons: Buttons
    @State private var hasCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(Theme.body.weight(.semibold))
            Text(text).font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
            Text(code.text).font(.system(size: 13, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true).accessibilityLabel("\(name): \(code.text)")
            FlowLayout(spacing: 6) {
                // The usual note at the bottom would cover these buttons.
                Button(hasCopied ? "Copied for 3 minutes" : "Copy code") { model.copyPrivately(code.text); hasCopied = true }.buttonStyle(QuietButtonStyle())
                buttons
            }
        }
        .card()
    }
}

extension View {
    fileprivate func card() -> some View { frame(maxWidth: .infinity, alignment: .leading).padding(12).background(Theme.raised, in: .rect(cornerRadius: 12)) }
}

/// One encrypted file with everything, in a folder of somebody’s choice.
struct BackupRows: View {
    static let card = "backup code", restore = "backup restore"
    let model: AppModel
    /// What appears may be below the edge of a small window.
    let show: (String) -> Void
    @State private var code: RecoveryCode?
    @State private var usesPassword = false
    @State private var password = ""
    @State private var again = ""
    @State private var objection: String?
    @State private var isTurningOff = false
    private var desk: BackupDesk { model.backups }

    var body: some View {
        Group { if desk.isOn { choices } else { offer } }.onChange(of: desk.isOn) { putAway() }
        RestoreRows(model: model) { show(Self.restore) }.id(Self.restore).setting("Restore a backup")
    }

    /// Neither a code nor a password stays here longer than it has to.
    private func putAway() { (code, usesPassword, password, again, objection) = (nil, false, "", "", nil) }

    private var passwordCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose a backup password").font(Theme.body.weight(.semibold))
            Text("Only this password opens your backups on another Mac. Nobody can reset it. The longer it is, the harder it is to guess, and a few words in a row are easy to remember.")
                .font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
            SecureField("At least 10 characters", text: $password).textFieldStyle(.roundedBorder).accessibilityLabel("Backup password")
            SecureField("The same again", text: $again).textFieldStyle(.roundedBorder).accessibilityLabel("Backup password again").onSubmit(usePassword)
                .onChange(of: password + "\n" + again) { objection = nil }
            if let objection { Text(objection).font(Theme.small).fixedSize(horizontal: false, vertical: true) }
            FlowLayout(spacing: 6) {
                Button(desk.isTurningOn ? "Setting up…" : "Choose a folder…", action: usePassword).buttonStyle(QuietButtonStyle()).disabled(desk.isTurningOn || password.isEmpty)
                Button("Use a code instead") { putAway(); code = .new() }.buttonStyle(QuietButtonStyle()).disabled(desk.isTurningOn)
                Button("Cancel", action: putAway).buttonStyle(QuietButtonStyle()).disabled(desk.isTurningOn)
            }
        }
        .card()
    }

    private func usePassword() {
        objection = BackupKey.objection(to: password, again: again)
        guard objection == nil, !desk.isTurningOn else { return }
        // The card stays in reach while somebody looks for a folder.
        let checked = password
        chooseFolder {
            guard usesPassword, code != nil else { return }
            guard password == checked, again == checked else { objection = "The password was changed meanwhile. Choose the folder again."; return }
            desk.turnOn(password: checked, in: $0)
        }
    }

    @ViewBuilder private var offer: some View {
        SettingRow(title: "Back up everything", note: desk.problem ?? "One encrypted file with all you keep here. It brings Verso back on a new Mac.") {
            if code == nil { Button("Turn on…") { code = .new() }.buttonStyle(QuietButtonStyle()) }
        }
        if code != nil, usesPassword {
            passwordCard.id(Self.card).task { show(Self.card) }.setting("Back up everything")
        } else if let code {
            CodeCard(title: "Keep this backup code outside this Mac", text: "Only this code opens your backups on another Mac. Nobody can make you a new one.", name: "Backup code", code: code, model: model) {
                Button("I’ve saved it. Choose a folder…") { chooseFolder { if self.code == code, !usesPassword { desk.turnOn(code, in: $0) } } }.buttonStyle(QuietButtonStyle())
                Button("Use a password instead") { usesPassword = true }.buttonStyle(QuietButtonStyle())
                Button("Cancel", action: putAway).buttonStyle(QuietButtonStyle())
            }
            .id(Self.card)
            .task { show(Self.card) }
            .setting("Back up everything")
        }
    }

    @ViewBuilder private var choices: some View {
        SettingRow(title: "Back up everything", note: desk.status(model.calendar)) {
            Button("Back up now") { desk.run() }.buttonStyle(QuietButtonStyle()).disabled(desk.isBusy)
        }
        SettingRow(title: "How often", note: "One that was missed is made up for.") {
            Picker("How often", selection: Binding { desk.often } set: { desk.often = $0 }) {
                Text("Daily").tag(BackupFolder.Often.daily)
                Text("Weekly").tag(BackupFolder.Often.weekly)
                Text("Monthly").tag(BackupFolder.Often.monthly)
            }
            .labelsHidden().fixedSize()
        }
        SettingRow(title: "Folder", note: (desk.folder?.path as NSString?).map { "\($0.abbreviatingWithTildeInPath). The last three from this Mac are kept." }) {
            Button("Change…") { chooseFolder { desk.move(to: $0) } }.buttonStyle(QuietButtonStyle())
        }
        VStack(alignment: .leading, spacing: 6) {
            Text("Also include").font(Theme.body)
            FlowLayout(spacing: 6) {
                part("Passwords and tokens", .signIns)
                part("Clipboard", .copies)
                part("Recordings", .recordings)
                part("Characters", .characters)
            }
            Text("Ideas, tasks, reminders, notebook and settings are always in it." + (desk.parts.contains(.signIns) ? "" : " Without passwords and tokens you sign in again on a new Mac.")
                 + (desk.parts.contains(.characters) ? "" : " Without characters you add yours again on a new Mac. They can take a lot of space."))
                .font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
        }
        .setting("Also include")
        SettingRow(title: "Turn off backups", note: isTurningOff ? "Your backups stay in the folder, and the same code or password still opens them. Next time you get a new code or choose a new password." : nil) {
            if isTurningOff { Button("Cancel") { isTurningOff = false }.buttonStyle(QuietButtonStyle()) }
            Button(isTurningOff ? "Turn off" : "Turn off…") { if isTurningOff { desk.turnOff() }; isTurningOff.toggle() }.buttonStyle(QuietButtonStyle())
        }
    }

    private func part(_ title: String, _ part: Backup.Parts) -> some View {
        FilterChip(title: title, isOn: desk.parts.contains(part)) { desk.include(part, !desk.parts.contains(part)) }
    }

    private func chooseFolder(_ use: @escaping (URL) -> Void) {
        let picker = NSOpenPanel()
        (picker.canChooseFiles, picker.canChooseDirectories, picker.canCreateDirectories) = (false, true, true)
        picker.message = "Best on another disk or in a folder that is synced, such as iCloud Drive."
        picker.directoryURL = desk.folder
        model.choose(with: picker, prompt: "Back up here", use: use)
    }
}

/// Also on the first page of the first start, for a new Mac. The button is in its title there.
struct RestoreRows: View {
    let model: AppModel
    var isShort = false
    var show: () -> Void = {}
    private var desk: BackupDesk { model.backups }

    var body: some View {
        if desk.isRestoring {
            SettingRow(title: "Restore a backup", note: desk.restoreProblem ?? "Your backup comes back the next time Verso starts.") {
                Button("Don’t restore") { desk.dontRestore() }.buttonStyle(QuietButtonStyle())
                Button("Restart") { model.actions.restart() }.buttonStyle(QuietButtonStyle())
            }
        } else if let found = desk.found {
            card(found).task { show() }
        } else if isShort {
            if let problem = desk.restoreProblem { Text(problem).font(Theme.small).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true) }
        } else {
            SettingRow(title: "Restore a backup", note: desk.restoreProblem ?? "What you have now is kept in a folder of its own.") {
                Button("Choose…") { Self.choose(model) }.buttonStyle(QuietButtonStyle())
            }
        }
    }

    private func card(_ found: BackupDesk.Found) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let manifest = found.manifest {
                Text("Backup from \(day(manifest.made))").font(Theme.body.weight(.semibold))
                Text("\(count(manifest.ideas, "idea")), \(count(manifest.tasks, "task")) and \(count(manifest.reminders, "reminder")). They take the place of what is here now, which stays in a folder called “Before restore”." + (manifest.parts.contains(.signIns) ? " Your passwords and tokens are replaced for good." : "") + (model.isEncrypted ? " Turn encryption on again afterwards." : ""))
                    .font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
            } else if desk.isLooking, desk.typed.isEmpty {
                Text("Opening…").font(Theme.body.weight(.semibold))
            } else if found.takesPassword {
                Text("Enter your backup password").font(Theme.body.weight(.semibold))
                Text("It is the one you chose when you turned backups on.").font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
                SecureField("Backup password", text: Binding { desk.typed } set: { desk.typed = $0 }).textFieldStyle(.roundedBorder).onSubmit(desk.enter).onDisappear { desk.typed = "" }
            } else {
                Text("Enter your backup code").font(Theme.body.weight(.semibold))
                Text("It is the code you saved when you turned backups on. Dashes and capital letters don’t matter.").font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
                TextField("Backup code", text: Binding { desk.typed } set: { desk.typed = $0 }, axis: .vertical)
                    .font(.system(size: 13, design: .monospaced)).lineLimit(2...4).autocorrectionDisabled().textFieldStyle(.roundedBorder).onSubmit(desk.enter)
            }
            if let problem = desk.restoreProblem ?? (model.converting == nil ? nil : "Restart Verso first, so that it can finish what you chose about encryption.") {
                Text(problem).font(Theme.small).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            }
            FlowLayout(spacing: 6) {
                if found.manifest != nil {
                    Button(desk.isLooking ? "Checking…" : desk.isBusy ? "Backing up…" : "Restore and restart") { desk.restore(model.actions.restart) }.buttonStyle(QuietButtonStyle()).disabled(desk.isLooking || desk.isBusy || model.converting != nil)
                } else if !desk.isLooking || !desk.typed.isEmpty {
                    Button(desk.isLooking ? "Opening…" : "Open", action: desk.enter).buttonStyle(QuietButtonStyle()).disabled(desk.isLooking || desk.typed.isEmpty)
                }
                Button("Cancel", action: desk.cancel).buttonStyle(QuietButtonStyle()).disabled(desk.isLooking && found.manifest != nil)
            }
        }
        .card()
    }

    private func count(_ number: Int, _ word: String) -> String { "\(number) \(word)\(number == 1 ? "" : "s")" }

    private func day(_ date: Date) -> String { date.formatted(Date.FormatStyle(calendar: model.calendar, timeZone: model.calendar.timeZone).day().month(.wide).year().hour().minute()) }

    static func choose(_ model: AppModel) {
        let desk = model.backups, picker = NSOpenPanel()
        if let type = UTType(filenameExtension: Backup.ending) { picker.allowedContentTypes = [type] }
        picker.message = "Choose a backup. Its name starts with “Verso” and the date."
        picker.directoryURL = desk.folder
        model.choose(with: picker, prompt: "Open") { desk.open($0) }
    }
}
