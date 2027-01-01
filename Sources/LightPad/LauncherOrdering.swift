import Foundation

/// Pure array transformations used by the editable launcher tabs.
enum LauncherOrdering {
    /// Moves `item` to the destination index, clamping the destination to the
    /// valid range. Returns `nil` when the item is missing or would not move.
    static func moving<Element: Equatable>(
        _ item: Element,
        in items: [Element],
        to destination: Int
    ) -> [Element]? {
        guard let source = items.firstIndex(of: item), !items.isEmpty else { return nil }
        let target = min(max(destination, 0), items.count - 1)
        guard target != source else { return nil }
        var result = items
        let moved = result.remove(at: source)
        result.insert(moved, at: target)
        return result
    }

    /// Replaces the values at the slots occupied by `visible` with
    /// `newVisible`, preserving every other slot in place. This is used when
    /// a filtered or limited projection (a category, or the visible prefix of
    /// a custom tab) is reordered without disturbing hidden entries.
    static func replacingProjection<Element: Hashable>(
        in elements: [Element],
        visible: [Element],
        with newVisible: [Element]
    ) -> [Element]? {
        guard !visible.isEmpty,
              newVisible.count == visible.count,
              Set(visible).count == visible.count,
              Set(newVisible).count == newVisible.count,
              Set(visible) == Set(newVisible)
        else { return nil }
        let visibleSet = Set(visible)
        let positions = elements.indices.filter { visibleSet.contains(elements[$0]) }
        guard positions.count == newVisible.count else { return nil }
        var result = elements
        for (position, value) in zip(positions, newVisible) {
            result[position] = value
        }
        return result
    }
}
