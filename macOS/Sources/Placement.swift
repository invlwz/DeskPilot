import AppKit

enum PanelPlacement {
    // AppKit uses a shared, bottom-up coordinate system. A lower display can
    // have maxY == 0 and still have a menu bar covering its top edge.
    static func frame(size: NSSize, anchorX: CGFloat, screen: NSRect,
                      visible: NSRect, menuHeight: CGFloat) -> NSRect {
        let area = screen.intersection(visible)
        // Allow for transient overshoot outside the steady NSWindow frame.
        let springMargin: CGFloat = 4
        let left = ceil(area.minX + 8 + springMargin)
        let right = floor(area.maxX - 8 - springMargin)
        let top = floor(min(area.maxY, screen.maxY - menuHeight) - 7 - springMargin)
        let bottom = ceil(area.minY + 8 + springMargin)
        let width = min(ceil(size.width), max(1, right - left))
        let height = min(ceil(size.height), max(1, top - bottom))
        let x = min(max(round(anchorX - width / 2), left), right - width)
        return NSRect(x: x, y: top - height, width: width, height: height)
    }
}
