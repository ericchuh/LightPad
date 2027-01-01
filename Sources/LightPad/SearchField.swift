import AppKit
import SwiftUI

struct SearchField: NSViewRepresentable {
    @Binding var text: String
    let focus: FocusCoordinator
    let cursorColor: NSColor

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = CursorColorTextField()
        field.delegate = context.coordinator
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 15, weight: .regular)
        field.textColor = .white
        // Keep the field quiet when empty: the search icon is the only hint.
        field.placeholderString = nil
        field.placeholderAttributedString = nil
        field.stringValue = text
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.cell?.usesSingleLineMode = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        focus.searchField = field
        field.cursorColor = cursorColor
        field.applyCursorColor()
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if let cursorField = field as? CursorColorTextField {
            cursorField.cursorColor = cursorColor
            cursorField.applyCursorColor()
        }
        if field.stringValue != text {
            field.stringValue = text
        }
        if field.window != nil {
            focus.searchField = field
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        private var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() {
                return
            }
            let value = field.stringValue
            if text.wrappedValue != value {
                text.wrappedValue = value
            }
        }
    }
}

private final class CursorColorTextField: NSTextField {
    var cursorColor: NSColor = .white

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        applyCursorColor()
        return result
    }

    func applyCursorColor() {
        guard let editor = currentEditor() as? NSTextView else { return }
        editor.insertionPointColor = cursorColor
    }
}
