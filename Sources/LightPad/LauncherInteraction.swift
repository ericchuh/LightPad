import Combine
import CoreGraphics

struct FolderMergePreview: Equatable, Identifiable {
    let targetEntryID: String
    let appIDs: [String]

    var id: String { targetEntryID }
}

/// High-frequency drag state lives separately from LauncherModel so moving the
/// pointer only invalidates the small drag overlay, not the whole app grid.
final class LauncherInteraction: ObservableObject {
    @Published var dragPoint: CGPoint = .zero
    @Published var dragEntry: LauncherEntry?
    @Published var targetIndex: Int?
    @Published var folderPreview: FolderMergePreview?

    func begin(entry: LauncherEntry, point: CGPoint, targetIndex: Int?) {
        dragEntry = entry
        dragPoint = point
        self.targetIndex = targetIndex
        folderPreview = nil
    }

    func reset() {
        if dragEntry != nil {
            dragEntry = nil
        }
        if targetIndex != nil {
            targetIndex = nil
        }
        if folderPreview != nil {
            folderPreview = nil
        }
    }
}

/// A small bridge for edge auto-scrolling while dragging. The SwiftUI grid owns
/// the ScrollPosition, so AppKit only sends scroll targets through this subject.
final class LauncherScrollDriver {
    let requests = PassthroughSubject<CGFloat, Never>()

    func scroll(to y: CGFloat) {
        requests.send(y)
    }
}
