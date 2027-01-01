import AppKit
import CoreGraphics
import Foundation

extension AppDelegate {
    /// Development helper: `--snapshot <path>` writes a PNG of the launcher window.
    /// Optional: `--snapshot-delay`, `--snapshot-query`, `--snapshot-selection`.
    /// Snapshot output must be opt-in on the command line; there is no hidden
    /// UserDefaults switch that can make a normal launch write a window image.
    func scheduleSnapshotIfRequested() {
        guard let path = argumentValue(for: "--snapshot") else { return }
        let delay = argumentValue(for: "--snapshot-delay").flatMap(Double.init) ?? 2.5

        let snapshotQuery = argumentValue(for: "--snapshot-query")
        let snapshotSelection = argumentValue(for: "--snapshot-selection").flatMap(Int.init)
        if snapshotQuery != nil || snapshotSelection != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self else { return }
                if let snapshotQuery {
                    self.model.query = snapshotQuery
                    DispatchQueue.main.async {
                        if let editor = self.model.focus.searchField?.currentEditor() as? NSTextView {
                            editor.selectedRange = NSRange(
                                location: (editor.string as NSString).length,
                                length: 0
                            )
                        }
                    }
                }
                if let snapshotSelection {
                    self.model.selectionIndex = snapshotSelection
                    self.model.keyboardNavigating = true
                }
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.model.refreshRunningApps()
            if self.saveWindowSnapshot(to: path) {
                NSLog("LightPad: snapshot saved to \(path)")
            } else {
                NSLog("LightPad: snapshot failed for \(path)")
            }
        }
    }

    func argumentValue(for flag: String) -> String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else {
            return nil
        }
        return arguments[index + 1]
    }

    func saveWindowSnapshot(to path: String) -> Bool {
        guard let targetWindow = NSApp.keyWindow ?? window else { return false }
        if let function = Self.windowImageFunction,
           let imageRef = function(
               .null,
               CGWindowListOption.optionIncludingWindow.rawValue,
               CGWindowID(targetWindow.windowNumber),
               CGWindowImageOption.boundsIgnoreFraming.union(.bestResolution).rawValue
           ) {
            let image = imageRef.takeRetainedValue()
            let representation = NSBitmapImageRep(cgImage: image)
            if let data = representation.representation(using: .png, properties: [:]),
               (try? data.write(to: URL(fileURLWithPath: path))) != nil {
                return true
            }
        }

        guard let contentView = targetWindow.contentView else { return false }
        let bounds = contentView.bounds
        guard let representation = contentView.bitmapImageRepForCachingDisplay(in: bounds) else {
            return false
        }
        contentView.cacheDisplay(in: bounds, to: representation)
        guard let data = representation.representation(using: .png, properties: [:]) else {
            return false
        }
        return (try? data.write(to: URL(fileURLWithPath: path))) != nil
    }
}
