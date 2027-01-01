import AppKit
import SwiftUI

/// A small borderless text field used for both inline folder renaming and the
/// folder title bar. It registers itself with `FocusCoordinator` so the global
/// key monitor can let the field editor handle Return, Escape and arrow keys.
struct FolderNameEditor: View {
    @ObservedObject var draft: FolderRenameDraft
    let focus: FocusCoordinator
    let fontSize: CGFloat
    let fontWeight: NSFont.Weight
    let alignment: NSTextAlignment
    let onSubmit: () -> Void
    let onCancel: () -> Void

    var body: some View {
        FolderNameField(
            text: $draft.text,
            focus: focus,
            fontSize: fontSize,
            fontWeight: fontWeight,
            alignment: alignment,
            onSubmit: onSubmit,
            onCancel: onCancel
        )
    }
}

private struct FolderNameField: NSViewRepresentable {
    @Binding var text: String
    let focus: FocusCoordinator
    let fontSize: CGFloat
    let fontWeight: NSFont.Weight
    let alignment: NSTextAlignment
    let onSubmit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: fontSize, weight: fontWeight)
        field.textColor = .white
        field.alignment = alignment
        field.stringValue = FolderNameRules.limited(text)
        field.placeholderString = nil
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.cell?.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        focus.renameField = field
        focus.focusRenameField()
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        field.font = NSFont.systemFont(ofSize: fontSize, weight: fontWeight)
        field.alignment = alignment
        focus.renameField = field
        if field.currentEditor() == nil, field.stringValue != text {
            field.stringValue = FolderNameRules.limited(text)
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FolderNameField
        private var isFinishing = false

        init(parent: FolderNameField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() {
                if parent.text != field.stringValue {
                    parent.text = field.stringValue
                }
                return
            }
            let limited = enforceLimit(field)
            if parent.text != limited {
                parent.text = limited
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard !isFinishing else { return }
            if let field = notification.object as? NSTextField {
                parent.text = FolderNameRules.limited(field.stringValue)
            }
            parent.onSubmit()
        }

        func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                commit(control)
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                cancel(control)
                return true
            }
            if commandSelector == #selector(NSResponder.insertTab(_:))
                || commandSelector == #selector(NSResponder.insertBacktab(_:)) {
                commit(control)
                return true
            }
            return false
        }

        private func commit(_ control: NSControl) {
            guard !isFinishing else { return }
            if let field = control as? NSTextField {
                parent.text = FolderNameRules.limited(field.stringValue)
            }
            isFinishing = true
            control.window?.makeFirstResponder(nil)
            isFinishing = false
            parent.onSubmit()
        }

        private func cancel(_ control: NSControl) {
            guard !isFinishing else { return }
            isFinishing = true
            control.window?.makeFirstResponder(nil)
            isFinishing = false
            parent.onCancel()
        }

        @discardableResult
        private func enforceLimit(_ field: NSTextField) -> String {
            let limited = FolderNameRules.limited(field.stringValue)
            guard limited != field.stringValue else { return limited }
            if let editor = field.currentEditor() as? NSTextView {
                editor.string = limited
                editor.setSelectedRange(
                    NSRange(location: (limited as NSString).length, length: 0)
                )
            } else {
                field.stringValue = limited
            }
            return limited
        }
    }
}
