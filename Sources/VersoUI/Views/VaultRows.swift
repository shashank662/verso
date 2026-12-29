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

    var body: some View {
        if let encrypts = model.converting {
            SettingRow(title: "Encrypt my data", note: encrypts ? "Verso encrypts everything the next time it starts." : "Verso makes everything readable the next time it starts.") {
                Button(encrypts ? "Don’t encrypt" : "Keep it encrypted") { model.keepAsItIs() }.buttonStyle(QuietButtonStyle())
                Button("Restart") { model.actions.restart() }.buttonStyle(QuietButtonStyle())
            }
        } else if model.isEncrypted {
            SettingRow(title: "Encrypt my data", note: isTurningOff ? "Any program you run can read Verso’s files again." : "On. Verso asks for Touch ID or your password each time it starts.") {
                if isTurningOff { Button("Cancel") { isTurningOff = false }.buttonStyle(QuietButtonStyle()) }
                Button(isTurningOff ? "Turn off and restart" : "Turn off…") { if isTurningOff { isTurningOff = false; model.decrypt() } else { isTurningOff = true } }
                    .buttonStyle(QuietButtonStyle())
            }
        } else {
            SettingRow(title: "Encrypt my data", note: SecureEnclave.isAvailable ? "Other programs can’t read Verso’s files then. Asks for Touch ID or your password each time it starts." : "This takes a Mac with Apple’s security chip.") {
                if code == nil {
                    Button("Set up…") { code = .new() }.buttonStyle(QuietButtonStyle()).disabled(!SecureEnclave.isAvailable)
                }
            }
            if let code {
                CodeCard(title: "Keep this recovery code outside this Mac", text: "If this Mac breaks or is erased, only this code opens your data. Nobody can make you a new one.", name: "Recovery code", code: code, model: model) {
                    Button("I’ve saved it. Encrypt and restart") { if model.encrypt(code) { self.code = nil } }.buttonStyle(QuietButtonStyle())
                    Button("Cancel") { self.code = nil }.buttonStyle(QuietButtonStyle())
                }
                .id(Self.card)
                .task { showCard() }
            }
        }
    }
}
