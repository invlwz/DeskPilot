import AppKit
import SwiftUI

@main struct PlacementTest {
    static func main() {
        let size = NSSize(width: 474, height: 545)
        let layouts: [(NSRect, NSRect)] = [
            (.init(x: 0, y: 0, width: 1920, height: 1080),
             .init(x: 0, y: 0, width: 1920, height: 1050)),
            (.init(x: 400, y: -789, width: 1100, height: 789),
             .init(x: 400, y: -706, width: 1100, height: 706)),
            (.init(x: -1920, y: 150, width: 1920, height: 1080),
             .init(x: -1850, y: 150, width: 1850, height: 1030))]
        for (bounds,visible) in layouts {
            for x in [bounds.minX, bounds.midX, bounds.maxX] {
                let frame = PanelPlacement.frame(size: size, anchorX: x, screen: bounds,
                                                 visible: visible, menuHeight: 30)
                precondition(frame.size == size && visible.contains(frame))
                precondition(frame.maxY <= bounds.maxY - 37 && frame.maxY <= visible.maxY - 7)
                precondition(frame.minX >= visible.minX + 8 && frame.maxX <= visible.maxX - 8)
            }
        }
        print("PASS geometry, left/center/right, 3 screen arrangements")
    }
}
