//
//  LaunchPromptCard.swift
//  iTerm2Companion
//
//  Shows the panel a streamed session shows on the Mac before its program
//  starts: a workgroup's Diff member waiting for changes (Run Anyway), or its
//  Code Review member waiting for a prompt (Start). The panel is a view over the
//  session on the Mac, so the video does not show it, and without this card the
//  session would look blank and could not be started from here.
//
//  The title, body, label, and button titles are the Mac's own strings, already
//  localized there, so they are shown verbatim.
//

import SwiftUI
import CompanionProtocol

struct LaunchPromptCard: View {
    let prompt: CompanionLaunchPrompt
    /// An answer was sent and the Mac has not acted on it yet.
    let isSending: Bool
    let onAnswer: (_ buttonID: String, _ text: String?) -> Void

    /// What the user typed, or nil if they have not touched the field, in which
    /// case it shows what the Mac's field holds.
    @State private var entered: String?
    @FocusState private var editorFocused: Bool

    private var text: Binding<String> {
        Binding(get: { entered ?? prompt.text },
                set: { entered = $0 })
    }

    var body: some View {
        VStack(spacing: 14) {
            Label("Waiting to start", systemImage: "pause.circle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if !prompt.title.isEmpty {
                Text(verbatim: prompt.title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
            }

            if !prompt.body.isEmpty {
                // A long body scrolls instead of pushing the buttons down. The
                // card is itself in a scroll view, whose unbounded height would
                // let any body fit, so the cap applies to the body's own size:
                // fixedSize asks for its ideal height, which is the text's, and
                // the frame limits that.
                ScrollView {
                    bodyText
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)
            }

            if let textLabel = prompt.textLabel {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: textLabel)
                            .font(.subheadline)
                        Spacer(minLength: 8)
                        if !prompt.savedTexts.isEmpty {
                            savedTextsMenu
                        }
                    }
                    TextEditor(text: text)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($editorFocused)
                        .frame(minHeight: 100, maxHeight: 200)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(Color(.secondarySystemBackground),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .disabled(isSending)
            }

            VStack(spacing: 8) {
                ForEach(prompt.buttons, id: \.id) { button in
                    answerButton(button)
                }
            }

            if isSending {
                ProgressView()
            }
        }
        .padding(20)
        .frame(maxWidth: 420)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(24)
    }

    private var bodyText: some View {
        Text(verbatim: prompt.body)
            .font(.subheadline)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var savedTextsMenu: some View {
        Menu {
            ForEach(Array(prompt.savedTexts.enumerated()), id: \.offset) { _, saved in
                Button {
                    entered = saved.text
                } label: {
                    Text(verbatim: saved.name)
                }
            }
        } label: {
            Label("Saved", systemImage: "text.badge.plus")
                .font(.subheadline)
        }
    }

    @ViewBuilder
    private func answerButton(_ button: CompanionLaunchPrompt.Button) -> some View {
        let label = Text(verbatim: button.title)
            .frame(maxWidth: .infinity)
        let action = {
            editorFocused = false
            onAnswer(button.id, prompt.textLabel == nil ? nil : text.wrappedValue)
        }
        if button.isDefault {
            Button(action: action) { label }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isSending)
        } else {
            Button(role: button.isCancel ? .cancel : nil, action: action) { label }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(isSending)
        }
    }
}
