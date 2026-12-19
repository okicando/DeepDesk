#if os(macOS)
import AppKit
import Observation
import SwiftUI
import XCTest
@testable import DeepDeskUI

@MainActor @Observable
private final class Draft {
    var text = "前后"
    var sent: [String] = []
}

private struct TestComposer: View {
    @Bindable var draft: Draft
    @FocusState private var editing: Bool

    var body: some View {
        PromptField(text: $draft.text, editing: $editing) {
            draft.sent.append(draft.text)
        }
        .frame(width: 400, height: 150)
        .onAppear { DispatchQueue.main.async { editing = true } }
    }
}

final class PromptFieldTests: XCTestCase {
    /// Exercise SwiftUI's actual multiline field, in an invisible window in the test process.
    @MainActor
    func testHardwareReturnEditingAndComposition() async throws {
        let app = NSApplication.shared
        let draft = Draft()
        let window = NSWindow(contentRect: NSRect(x: -3000, y: -3000, width: 400, height: 150),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.alphaValue = 0
        window.contentView = NSHostingView(rootView: TestComposer(draft: draft))
        window.orderBack(nil)
        defer { window.orderOut(nil) }

        let deadline = ContinuousClock.now + .seconds(3)
        while !(window.firstResponder is NSTextView), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.setSelectedRange(NSRange(location: 1, length: 0))

        func press(_ flags: NSEvent.ModifierFlags = [], repeated: Bool = false) throws {
            let keypad = flags.contains(.numericPad)
            let characters = keypad ? "\u{3}" : "\r"
            let key = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: repeated, keyCode: keypad ? 76 : 36
            ))
            // Dequeue through the app so NSApp.currentEvent points at this specific window.
            app.postEvent(key, atStart: true)
            let event = try XCTUnwrap(app.nextEvent(matching: .keyDown, until: .distantPast,
                                                    inMode: .default, dequeue: true))
            guard event.window === window else { return XCTFail("Unexpected keyboard event target") }
            window.sendEvent(event)
        }

        try press()
        try press(repeated: true)
        try press(.numericPad)
        try press(.command)
        XCTAssertEqual(draft.sent, ["前后", "前后", "前后"])

        try press(.shift)
        XCTAssertEqual(editor.string, "前\n后")
        try press([.shift, .numericPad])
        XCTAssertEqual(editor.string, "前\n\n后")
        editor.setSelectedRange(NSRange(location: 1, length: 2))
        try press(.shift)
        XCTAssertEqual(editor.string, "前\n后")
        XCTAssertEqual(draft.sent.count, 3)

        // Simulate the marked range used by Chinese input methods without changing the user's IME.
        editor.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0),
                             replacementRange: editor.selectedRange())
        XCTAssertTrue(editor.hasMarkedText())
        try press()
        XCTAssertEqual(draft.sent.count, 3)
        XCTAssertFalse(editor.hasMarkedText())
        try press()
        XCTAssertEqual(draft.sent.count, 4)
        XCTAssertEqual(draft.sent.last, "前\npin后")

        editor.setSelectedRange(NSRange(location: 5, length: 0))
        editor.insertText("多行\n输入", replacementRange: editor.selectedRange())
        XCTAssertEqual(editor.string, "前\npin多行\n输入后")
        XCTAssertEqual(draft.sent.count, 4)
    }
}
#endif
