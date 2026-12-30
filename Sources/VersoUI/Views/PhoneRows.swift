import SwiftUI
import VersoCore

/// Alerts on the iPhone. Four steps until it is connected, and after that the little there is to choose.
struct PhoneRows: View {
    @Bindable var phone: PhoneDesk
    let focusRequest: Int
    @Environment(\.accent) private var accent
    @Environment(\.isEnabled) private var isEnabled
    private enum Code { case user, token }
    @FocusState private var typing: Code?
    @State private var hasChosen = false
    /// The first one that is still missing. Whoever comes back with it can paste it right away.
    private var next: Code? { PhoneAccess.code(phone.user) == nil ? .user : PhoneAccess.code(phone.token) == nil ? .token : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if phone.isOn { choices } else { steps }
            if let problem = phone.problem { note(problem, tint: Theme.late) }
            note("Nothing can be sent while this Mac sleeps.")
        }
        .task(id: focusRequest) {
            // A quick return reuses the field editor. A new window can pick its first field during layout.
            await Task.yield()
            // Underneath the results of a search it is not the one that is asked.
            guard !Task.isCancelled, isEnabled else { return }
            let returning = phone.isLookedFor, wanted = next
            phone.isLookedFor = false
            // By itself, macOS gives the keyboard to the first field, whatever is in it.
            guard !phone.isOn, returning || wanted == nil else { return }
            // The first click or keystroke ends our say in where the keyboard goes.
            hasChosen = false
            let input = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { event in
                MainActor.assumeIsolated { hasChosen = true }
                return event
            }
            defer { if let input { NSEvent.removeMonitor(input) } }
            for _ in 0..<8 {
                guard !Task.isCancelled, !hasChosen, !phone.isOn else { return }
                if let wanted {
                    if typing == wanted { return }
                    typing = wanted
                } else {
                    typing = nil
                    for window in NSApp.windows where window.isVisible {
                        if (window.firstResponder as? NSTextView)?.delegate is NSSecureTextField { window.makeFirstResponder(nil) }
                    }
                }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
    }

    // MARK: Connected

    @ViewBuilder private var choices: some View {
        SettingRow(title: "When to send", note: "Away means locked, or untouched for \(WatchJudge.wait(phone.patience)).") {
            FilterChip(title: "When I’m away", isOn: !phone.isAlways) { phone.isAlways = false }
            FilterChip(title: "Always", isOn: phone.isAlways) { phone.isAlways = true }.accessibilityLabel("Always send to iPhone")
        }
        FlowLayout(spacing: 8) {
            Button(phone.isBusy ? "Sending…" : "Send a test") { phone.test() }.disabled(phone.isBusy)
            Button("Copy the key") { phone.copyKey() }
            Button("Disconnect") { phone.disconnect() }.buttonStyle(QuietButtonStyle(tint: Theme.late)).disabled(phone.isBusy)
        }
        .buttonStyle(QuietButtonStyle())
        // Still there for whoever comes back from the iPhone with a question, but not the next day.
        if let at = phone.testedAt, at.timeIntervalSinceNow > -600 { note("Sent. If your iPhone can’t show what it says, paste the key into Pushover’s settings there.") }
    }

    // MARK: Not yet

    @ViewBuilder private var steps: some View {
        note("What Verso has to say can reach your iPhone through the app Pushover, readable only there. It’s free for 30 days, then about $5 once.")
        step(1, "Pushover on your iPhone", "Get the app and sign up there.") { way("https://pushover.net/clients/ios") }
        step(2, "User key", "Shown on pushover.net.", isDone: PhoneAccess.code(phone.user) != nil) { code("User key", $phone.user, .user); way("https://pushover.net") }
        step(3, "API token", "Make an app there. Call it Verso.", isDone: PhoneAccess.code(phone.token) != nil) { code("API token", $phone.token, .token); way("https://pushover.net/apps/build") }
        step(4, "Encryption key", "Paste it into Pushover’s settings on the iPhone.", isDone: phone.hasCopied) { Button("Copy") { phone.copyKey() }.buttonStyle(QuietButtonStyle()).accessibilityLabel("Copy the encryption key") }
        Button(phone.isBusy ? "Sending…" : "Connect and send a test") { phone.connect() }.buttonStyle(PrimaryButtonStyle()).disabled(!phone.canConnect || phone.isBusy)
    }

    /// What to do on the left, and what it takes on the right. The number turns into a check mark.
    private func step(_ number: Int, _ title: String, _ about: String, isDone: Bool = false, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 8) {
            ZStack {
                if isDone { Image(systemName: "checkmark").font(.system(size: 9.5, weight: .heavy)).foregroundStyle(Theme.good) } else { Text(number, format: .number).font(Theme.smallStrong).foregroundStyle(Theme.ink3) }
            }
            .frame(width: 12, height: 17).accessibilityElement().accessibilityLabel(isDone ? "\(title), done" : "Step \(number)")
            SettingRow(title: title, note: about, control: control)
        }
    }

    /// Never shown as it is. Whether it can be right is what the check mark says.
    private func code(_ name: String, _ text: Binding<String>, _ code: Code) -> some View {
        SecureField("", text: text).textFieldStyle(.plain).font(Theme.body).focused($typing, equals: code).onSubmit { phone.connect() }.disabled(phone.isBusy).accessibilityLabel(name)
            // The field would draw a prompt of its own like text that is already there.
            .overlay(alignment: .leading) { if text.wrappedValue.isEmpty { Text("Paste it here").font(Theme.small).foregroundStyle(Theme.ink3).allowsHitTesting(false).accessibilityHidden(true) } }
            .padding(.horizontal, 11).frame(width: 128, height: 28).background(Theme.raised, in: .rect(cornerRadius: 8))
            .overlay(Outline(shape: RoundedRectangle(cornerRadius: 8), color: typing == code ? accent.color : Theme.line, width: typing == code ? 1.5 : 1))
            .onChange(of: typing) {
                guard typing == code else { return }
                for window in NSApp.windows where window.isVisible {
                    guard let editor = window.firstResponder as? NSTextView, editor.delegate is NSSecureTextField else { continue }
                    editor.insertionPointColor = NSColor(accent.color)
                }
            }
    }

    private func way(_ address: String) -> some View {
        IconButton(symbol: "arrow.up.right", name: "Open \(address.dropFirst(8))", tint: accent.color) {
            guard let url = URL(string: address) else { return }
            phone.isLookedFor = true
            phone.browse(url)
        }
    }

    private func note(_ text: String, tint: Color = Theme.ink2) -> some View { Text(text).font(Theme.small).foregroundStyle(tint).fixedSize(horizontal: false, vertical: true) }
}
