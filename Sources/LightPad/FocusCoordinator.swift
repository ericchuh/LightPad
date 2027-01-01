import AppKit

final class FocusCoordinator {
    weak var searchField: NSTextField?
    weak var renameField: NSTextField?

    func focusSearchField() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let field = self.searchField, let window = field.window else { return }
            window.makeFirstResponder(field)
        }
    }

    func focusRenameField() {
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  let field = self.renameField,
                  let window = field.window
            else { return }
            window.makeFirstResponder(field)
            if let editor = field.currentEditor() as? NSTextView {
                editor.selectAll(nil)
            }
        }
    }
}
