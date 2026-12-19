import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Scope hardware Return to the composer. The separate draft editor keeps
/// normal multiline behaviour, and pasting a newline never submits a draft.
struct PromptField: View {
    @Binding var text: String
    var editing: FocusState<Bool>.Binding
    let send: () -> Void

    #if os(macOS)
    private static var editor: NSTextView? {
        (NSApp.currentEvent?.window ?? NSApp.keyWindow)?.firstResponder as? NSTextView
    }
    static var composing: Bool { editor?.hasMarkedText() == true }
    #endif

    var body: some View {
        TextField("输入问题，或导入材料…", text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.body)
            .lineLimit(2...7)
            .autocorrectionDisabled()
            .focused(editing)
            .accessibilityIdentifier("prompt")
            #if os(macOS)
            .onKeyPress(phases: [.down, .repeat]) { press in
                // A physical keypad Enter produces ETX and the numericPad flag on macOS.
                guard ["\r", "\n", "\u{3}"].contains(press.key.character) else { return .ignored }
                let modifiers = press.modifiers.intersection([.shift, .control, .command, .option])
                guard !Self.composing else { return .ignored }
                if modifiers == .shift, let editor = Self.editor {
                    editor.insertNewlineIgnoringFieldEditor(nil)
                    return .handled
                }
                guard modifiers.isEmpty || modifiers == .command else { return .ignored }
                if press.phase == .down { send() }
                return .handled
            }
            #endif
    }
}
