import SwiftUI
import VersoCore

/// The prompt that was made from what is in the field above. It takes the place of the list until somebody is done with it.
struct PromptCard: View {
    let model: AppModel

    var body: some View {
        @Bindable var prompts = model.ask.prompts
        let desk = model.ask
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Prompt").font(Theme.strong)
                Text(prompts.isWriting ? "\(prompts.writer.title) is writing it…" : "written by \(prompts.writer.title)").font(Theme.small).foregroundStyle(Theme.ink3).lineLimit(1)
                Spacer(minLength: 0)
                if prompts.isWriting {
                    Button("Stop") { prompts.stop() }.buttonStyle(QuietButtonStyle()).fixedSize()
                } else { IconButton(symbol: "xmark", name: "Remove the prompt", size: 22) { model.dropPrompt() } }
            }
            .frame(height: 28)
            // Made in another window, or the field says something else by now.
            if !prompts.request.isEmpty, desk.drafts[0]?.trimmingCharacters(in: .whitespacesAndNewlines) != prompts.request {
                Text("From: \(prompts.request.rowPreview)").font(Theme.small).foregroundStyle(Theme.ink2).lineLimit(2).help(prompts.request.rowPreview)
            }
            if let problem = prompts.problem {
                Text(problem).font(Theme.small).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
            }
            if prompts.isWriting || !prompts.text.isEmpty {
                ScrollView {
                    Group {
                        if let live = prompts.live {
                            if live.isEmpty { MagicView(trick: .lines, tint: model.accent.color).frame(height: 74).padding(.vertical, 4) } else { Text(live).lineSpacing(2) }
                        }
                        // What it says can be put right by hand.
                        else { Field("Prompt", text: $prompts.text, axis: .vertical).textFieldStyle(.plain).takesParagraphs().accessibilityLabel("Prompt") }
                    }
                    .font(Theme.body).frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                .background(Theme.raised, in: .rect(cornerRadius: Theme.corner)).overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(Theme.line))
            }
            if !prompts.isWriting {
                HStack(spacing: 6) {
                    if !prompts.text.isEmpty {
                        Button("Copy") { model.copyPrompt() }.buttonStyle(PrimaryButtonStyle()).fixedSize()
                        Button("Ask \(desk.current.title)") { model.askWithPrompt() }.buttonStyle(QuietButtonStyle()).fixedSize().disabled(desk.needsFolder)
                            .help(desk.needsFolder ? "Choose a project first" : "Asks with this prompt in place of what you typed")
                    }
                    Spacer(minLength: 0)
                    Button("Again") { model.makePrompt(prompts.request) }.buttonStyle(QuietButtonStyle()).fixedSize().disabled(desk.writer == nil || prompts.request.isEmpty)
                        .help("Writes another one from the same words")
                }
            }
        }
        .padding(.horizontal, Theme.gutter).padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Turns what is typed into a prompt.
struct PromptButton: View {
    let model: AppModel
    let request: String
    let done: (Bool) -> Void

    var body: some View {
        let prompts = model.ask.prompts
        if prompts.isWriting {
            MagicView(trick: .wand, tint: model.accent.color).frame(width: 26, height: 26)
                .contentShape(.rect).help("\(prompts.writer.title) is writing your prompt")
                .accessibilityElement().accessibilityLabel("\(prompts.writer.title) is writing your prompt")
        } else {
            IconButton(symbol: "wand.and.sparkles", name: "Make a prompt", tint: isEmpty ? Theme.ink3 : model.accent.color, size: 26,
                       help: isEmpty ? "Type what you want, then press this to turn it into a full prompt (⌘⏎)" : "Turns what you typed into a full prompt you can copy or ask with (⌘⏎)") { done(model.makePrompt(request)) }
                .keyboardShortcut(.return, modifiers: .command).disabled(isEmpty)
        }
    }
    private var isEmpty: Bool { request.allSatisfy(\.isWhitespace) }
}
