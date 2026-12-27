import AppKit
import CryptoKit
import SwiftUI
import VersoCore

/// Encrypting everything Verso keeps. Off unless somebody wants it.
struct VaultRows: View {
    static let card = "recovery code"
    let model: AppModel
    /// The code appears below the edge of a small window.
    let showCard: () -> Void
    @State private var code: RecoveryCode?
    @State private var isTurningOff = false
    @State private var hasCopied = false

    var body: some View {
        if model.isEncrypted {
            SettingRow(title: "Encrypt my data", note: isTurningOff ? "Any program you run can read Verso’s files again." : "On. Verso asks for Touch ID or your password each time it starts.") {
                if isTurningOff { Button("Cancel") { isTurningOff = false }.buttonStyle(QuietButtonStyle()) }
                Button(isTurningOff ? "Turn off and restart" : "Turn off…") { if isTurningOff { model.decrypt() } else { isTurningOff = true } }
                    .buttonStyle(QuietButtonStyle())
            }
        } else {
            SettingRow(title: "Encrypt my data", note: SecureEnclave.isAvailable ? "Other programs can’t read Verso’s files then. Asks for Touch ID or your password each time it starts." : "This takes a Mac with Apple’s security chip.") {
                if code == nil {
                    Button("Set up…") { code = .new(); hasCopied = false }.buttonStyle(QuietButtonStyle()).disabled(!SecureEnclave.isAvailable)
                }
            }
            if let code {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Keep this recovery code outside this Mac").font(Theme.body.weight(.semibold))
                    Text("If this Mac breaks or is erased, only this code opens your data. Nobody can make you a new one.")
                        .font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
                    Text(code.text).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true).accessibilityLabel("Recovery code: \(code.text)")
                    FlowLayout(spacing: 6) {
                        // The usual note at the bottom would cover these buttons.
                        Button(hasCopied ? "Copied" : "Copy code") { model.copyPrivately(code.text); hasCopied = true }.buttonStyle(QuietButtonStyle())
                        Button("I’ve saved it. Encrypt and restart") { model.encrypt(code) }.buttonStyle(QuietButtonStyle())
                        Button("Cancel") { self.code = nil }.buttonStyle(QuietButtonStyle())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12).background(Theme.raised, in: .rect(cornerRadius: 12))
                .id(Self.card)
                .task { showCard() }
            }
        }
    }
}
