import CoreGraphics

/// Shared geometry for the launcher. The views and the app delegate both use
/// this so global hit-testing, fade bands and launch-animation origins always
/// match the visible grid, including when the icon-size setting changes.
enum LauncherMetrics {
    static let gridMaxWidth: CGFloat = 1800
    static let horizontalPadding: CGFloat = 80
    static let searchTopPadding: CGFloat = 46
    static let searchBarWidth: CGFloat = 300
    static let searchBarHeight: CGFloat = 38
    static let headerBottomGap: CGFloat = 22
    static let footerBottomPadding: CGFloat = 18
    static let footerHeight: CGFloat = 20
    static let tabBarHeight: CGFloat = 28
    static let tabBarBottomGap: CGFloat = 10
    static let tabBarPillSpacing: CGFloat = 8
    static let tabBarHorizontalPadding: CGFloat = 18
    static let gridContentTopPadding: CGFloat = 4
    static let gridBottomClearance: CGFloat = 140
    static let columnSpacing: CGFloat = 8
    static let tileIconTopPadding: CGFloat = 8
    static let tileLabelHeight: CGFloat = 32
    static let tileDotHeight: CGFloat = 5
    static let tileVerticalSpacing: CGFloat = 8
    static let tileBottomPadding: CGFloat = 4
    static let bottomFadeHeight: CGFloat = 160
    static let tabBarFadeHeight: CGFloat = 200
    static let defaultIconSize: CGFloat = 96
    static let minIconSize: CGFloat = 72
    static let maxIconSize: CGFloat = 112
    static let tileHorizontalPadding: CGFloat = 8

    /// Everything in a tile except the icon itself. The vertical gap between
    /// icons is `rowSpacing + tileChromeHeight`.
    static let tileChromeHeight: CGFloat =
        tileIconTopPadding
        + tileVerticalSpacing
        + tileLabelHeight
        + tileVerticalSpacing
        + tileDotHeight
        + tileBottomPadding

    static var gridTopInset: CGFloat {
        searchTopPadding + searchBarHeight + headerBottomGap
    }

    static func tabBarTop(viewportHeight: CGFloat) -> CGFloat {
        viewportHeight
            - footerBottomPadding
            - footerHeight
            - tabBarBottomGap
            - tabBarHeight
    }

    static func tabBarBandRect(
        viewportWidth: CGFloat,
        viewportHeight: CGFloat
    ) -> CGRect {
        CGRect(
            x: 0,
            y: tabBarTop(viewportHeight: viewportHeight),
            width: viewportWidth,
            height: tabBarHeight
        )
    }

    /// The top of the scroll fade starts just inside the search field's lower
    /// edge and becomes fully opaque at the first row of icons.
    static var scrollTopFadeStart: CGFloat {
        searchTopPadding + searchBarHeight - 10
    }

    static var scrollTopFadeEnd: CGFloat {
        gridTopInset + gridContentTopPadding + tileIconTopPadding
    }

    struct GridLayout: Equatable {
        let viewportWidth: CGFloat
        let iconSize: CGFloat
        let columns: Int
        let cellWidth: CGFloat
        let horizontalGap: CGFloat
        let rowSpacing: CGFloat

        var tileHeight: CGFloat {
            iconSize + tileChromeHeight
        }

        var rowPitch: CGFloat {
            tileHeight + rowSpacing
        }
    }

    /// Column count grows as icons shrink. The target horizontal gap is
    /// proportional to the icon size, so an 8th column fits at around 88 pt
    /// (and a 9th around 77 pt). Vertical gaps are then matched to the
    /// horizontal gap, giving the grid one consistent rhythm at every size.
    static func layout(viewportWidth: CGFloat, iconSize: CGFloat) -> GridLayout {
        let width = max(viewportWidth, 1)
        let size = min(max(iconSize, minIconSize), maxIconSize)
        let layoutWidth = min(width, gridMaxWidth)
        let contentWidth = max(layoutWidth - horizontalPadding * 2, 0)
        let targetGap = size * 0.875
        let unit = size + targetGap + columnSpacing
        let proposed = unit > 0 ? Int((contentWidth + targetGap + columnSpacing) / unit) : 0
        let columns = min(9, max(5, proposed))
        let cellWidth = max(
            (contentWidth - CGFloat(columns - 1) * columnSpacing) / CGFloat(columns),
            1
        )
        let horizontalGap = max(cellWidth - size, 0)
        let rowSpacing = max(horizontalGap - tileChromeHeight, 0)

        return GridLayout(
            viewportWidth: width,
            iconSize: size,
            columns: columns,
            cellWidth: cellWidth,
            horizontalGap: horizontalGap,
            rowSpacing: rowSpacing
        )
    }

    static func tileHeight(iconSize: CGFloat) -> CGFloat {
        iconSize + tileChromeHeight
    }

    static func gridOriginX(viewportWidth: CGFloat) -> CGFloat {
        let width = min(viewportWidth, gridMaxWidth)
        return (viewportWidth - width) / 2 + horizontalPadding
    }

    static func searchBarRect(viewportWidth: CGFloat) -> CGRect {
        CGRect(
            x: (viewportWidth - searchBarWidth) / 2,
            y: searchTopPadding,
            width: searchBarWidth,
            height: searchBarHeight
        )
    }

    static func labelScale(iconSize: CGFloat) -> CGFloat {
        max(0.88, min(1.10, iconSize / defaultIconSize))
    }

    static func labelWidth(iconSize: CGFloat) -> CGFloat {
        min(124 * labelScale(iconSize: iconSize), 150)
    }

    struct TileFrames {
        let tile: CGRect
        let icon: CGRect
    }

    static func frames(
        for index: Int,
        layout: GridLayout,
        scrollOffset: CGFloat
    ) -> TileFrames? {
        guard layout.columns > 0, index >= 0 else { return nil }
        let row = index / layout.columns
        let column = index % layout.columns
        let originX = gridOriginX(viewportWidth: layout.viewportWidth)
        let tileTop = gridTopInset
            + gridContentTopPadding
            + CGFloat(row) * layout.rowPitch
            - scrollOffset
        let tileX = originX
            + CGFloat(column) * (layout.cellWidth + columnSpacing)
        let tile = CGRect(
            x: tileX,
            y: tileTop,
            width: layout.cellWidth,
            height: layout.tileHeight
        )
        let icon = CGRect(
            x: tileX + (layout.cellWidth - layout.iconSize) / 2,
            y: tileTop + tileIconTopPadding,
            width: layout.iconSize,
            height: layout.iconSize
        )
        return TileFrames(tile: tile, icon: icon)
    }

    /// The visual frame of an icon as it is rendered in the grid. A selected
    /// tile is enlarged and lifted by SwiftUI, so the launch overlay must use
    /// the same frame or the animation starts from a visibly different spot.
    static func launchIconRect(
        icon: CGRect,
        iconSize: CGFloat,
        isSelected: Bool
    ) -> CGRect {
        guard isSelected else { return icon }
        let scale = iconSize / defaultIconSize
        let center = CGPoint(x: icon.midX, y: icon.midY - 6 * scale)
        let side = icon.width * 1.20
        return CGRect(
            x: center.x - side / 2,
            y: center.y - side / 2,
            width: side,
            height: side
        )
    }

    /// The slightly enlarged frame used by the in-place launch animation.
    static func launchOverlayRect(
        from sourceRect: CGRect,
        growth: CGFloat = 1.12
    ) -> CGRect {
        let side = sourceRect.width * growth
        return CGRect(
            x: sourceRect.midX - side / 2,
            y: sourceRect.midY - side / 2,
            width: side,
            height: side
        )
    }

    /// The visible app tile (icon, label, running dot and its small padding)
    /// centered inside the much larger grid cell. The padding between this
    /// frame and the cell edge is intentionally inert: the grid is only a
    /// snapping gauge, not a hover or click target.
    static func itemFrame(
        for index: Int,
        layout: GridLayout,
        scrollOffset: CGFloat
    ) -> CGRect? {
        guard let base = frames(
            for: index,
            layout: layout,
            scrollOffset: scrollOffset
        ) else { return nil }
        let width = max(layout.iconSize, labelWidth(iconSize: layout.iconSize))
            + tileHorizontalPadding * 2
        return CGRect(
            x: base.tile.midX - width / 2,
            y: base.tile.minY,
            width: width,
            height: base.tile.height
        )
    }

    /// The name label's on-screen rectangle. Folder titles use this exact frame
    /// both for the inline rename field and for click detection.
    static func labelFrame(
        for index: Int,
        layout: GridLayout,
        scrollOffset: CGFloat
    ) -> CGRect? {
        guard let base = frames(
            for: index,
            layout: layout,
            scrollOffset: scrollOffset
        ) else { return nil }
        let width = labelWidth(iconSize: layout.iconSize)
        return CGRect(
            x: base.tile.midX - width / 2,
            y: base.icon.maxY + tileVerticalSpacing,
            width: width,
            height: tileLabelHeight
        )
    }

    /// Returns the visible item under a top-left-origin window point, ignoring
    /// the blank margins of the grid cell. Callers that need reserved chrome
    /// (header, footer) handle those bands first.
    static func itemIndex(
        at point: CGPoint,
        itemCount: Int,
        layout: GridLayout,
        scrollOffset: CGFloat
    ) -> Int? {
        guard let index = tileIndex(
            at: point,
            itemCount: itemCount,
            layout: layout,
            scrollOffset: scrollOffset
        ), let frame = itemFrame(
            for: index,
            layout: layout,
            scrollOffset: scrollOffset
        ), frame.contains(point)
        else { return nil }
        return index
    }

    /// Returns the tile index under a point, including the label area, or nil
    /// when the point is outside the grid.
    static func tileIndex(
        at point: CGPoint,
        itemCount: Int,
        layout: GridLayout,
        scrollOffset: CGFloat
    ) -> Int? {
        guard layout.columns > 0, itemCount > 0 else { return nil }
        let contentTop = gridTopInset + gridContentTopPadding - scrollOffset
        let y = point.y - contentTop
        guard y >= 0 else { return nil }
        let row = Int(y / layout.rowPitch)
        let withinRow = y - CGFloat(row) * layout.rowPitch
        guard withinRow <= layout.tileHeight else { return nil }

        let originX = gridOriginX(viewportWidth: layout.viewportWidth)
        let x = point.x - originX
        guard x >= 0 else { return nil }
        let columnPitch = layout.cellWidth + columnSpacing
        let column = Int(x / columnPitch)
        guard column >= 0, column < layout.columns else { return nil }
        let withinColumn = x - CGFloat(column) * columnPitch
        guard withinColumn <= layout.cellWidth else { return nil }

        let index = row * layout.columns + column
        return index >= 0 && index < itemCount ? index : nil
    }

    /// Maps a drag point to the nearest grid cell / insertion index. Points
    /// above the first row map to 0; points past the last item map to the last
    /// cell, so releasing over empty space still lands on a real grid position.
    static func dropIndex(
        at point: CGPoint,
        itemCount: Int,
        layout: GridLayout,
        scrollOffset: CGFloat
    ) -> Int? {
        guard layout.columns > 0, itemCount > 0 else { return nil }
        let contentTop = gridTopInset + gridContentTopPadding - scrollOffset
        let originX = gridOriginX(viewportWidth: layout.viewportWidth)

        let y = point.y - contentTop
        if y < 0 { return 0 }
        let row = max(0, Int(y / layout.rowPitch))

        let columnPitch = layout.cellWidth + columnSpacing
        let x = point.x - originX
        let column = min(max(0, Int(x / columnPitch)), layout.columns - 1)

        let index = row * layout.columns + column
        return min(max(index, 0), itemCount - 1)
    }
}
