import SwiftUI
import Combine

final class PanelWindow: NSObject, NSPopoverDelegate {
    private let host: NSHostingController<Panel>
    private let popover = NSPopover()
    // The status item can report a different screen from the clicked copy.
    // A clear, noninteractive 2 pt anchor gives AppKit a local positioning view.
    private let anchor = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 2, height: 2),
                                 styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
    private var anchorX: CGFloat = 0
    private var display: NSNumber?
    private var loginChange: AnyCancellable?
    private var panelChange: AnyCancellable?
    var isVisible: Bool { popover.isShown }
    var frame: NSRect { host.view.window?.frame ?? .zero }
    var animates: Bool { popover.animates }

    init(controller: Controller) {
        host = NSHostingController(rootView: Panel(c: controller))
        super.init()
        anchor.isReleasedWhenClosed = false
        anchor.isOpaque = false
        anchor.backgroundColor = .clear
        anchor.hasShadow = false
        anchor.ignoresMouseEvents = true
        anchor.hidesOnDeactivate = false
        anchor.level = .popUpMenu
        anchor.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        anchor.animationBehavior = .none
        anchor.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 2, height: 2))

        host.sizingOptions = []
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = host
        panelChange = Publishers.CombineLatest3(controller.peer.$session.map{!$0.isEmpty}.removeDuplicates(),
            controller.$currentPair.removeDuplicates(),controller.$catalog.removeDuplicates()).dropFirst()
            .debounce(for:.milliseconds(40),scheduler:DispatchQueue.main).sink { [weak self] _ in self?.reposition() }
        loginChange = Publishers.CombineLatest3(controller.$loginNote.removeDuplicates(),
            controller.$selectedID.removeDuplicates(),controller.$planError.removeDuplicates()).dropFirst()
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reposition() }
    }

    func dismiss() {
        if isVisible { popover.performClose(nil) }
    }

    func popoverDidShow(_ notification: Notification) {
        // A display can disconnect while the system is animating the popover.
        guard let screen = NSScreen.screens.first(where: { identifier($0) == display }) else {
            closeImmediately()
            return
        }
        checkBounds(on: screen)
    }

    func popoverDidClose(_ notification: Notification) {
        anchor.orderOut(nil)
    }

    private func identifier(_ screen: NSScreen) -> NSNumber? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    }

    func present(on screen: NSScreen, at x: CGFloat) {
        display = identifier(screen)
        anchorX = x
        guard let view = anchor.contentView, place(on: screen) else { return }
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        anchor.orderFrontRegardless()
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        checkBounds(on: screen)
    }

    func reposition() {
        guard isVisible else { return }
        guard let screen = NSScreen.screens.first(where: { identifier($0) == display }),
              place(on: screen) else {
            closeImmediately()
            return
        }
        popover.positioningRect = anchor.contentView?.bounds ?? .zero
        checkBounds(on: screen)
    }

    private func closeImmediately() {
        popover.animates = false
        popover.close()
        anchor.orderOut(nil)
    }

    private func place(on screen: NSScreen) -> Bool {
        host.rootView = Panel(c: host.rootView.c)
        host.view.layoutSubtreeIfNeeded()
        let size = host.sizeThatFits(in: NSSize(width: 474, height: 1000))
        // Reserve room for the system popover surround (13 pt per side here).
        let envelope = NSSize(width: size.width + 32, height: size.height + 32)
        let menu = max(30, NSStatusBar.system.thickness, screen.safeAreaInsets.top)
        let rect = PanelPlacement.frame(size: envelope, anchorX: anchorX,
                                        screen: screen.frame, visible: screen.visibleFrame,
                                        menuHeight: menu)
        guard rect.width >= envelope.width, rect.height >= envelope.height else { return false }
        // Synchronize all three sizes before AppKit computes the animation origin.
        // A late SwiftUI resize can shift the popover across a shared screen edge.
        host.view.setFrameSize(size)
        host.preferredContentSize = size
        popover.contentSize = size
        anchor.setFrame(NSRect(x: rect.midX - 1, y: rect.maxY, width: 2, height: 2),
                        display: false, animate: false)
        return true
    }

    private func checkBounds(on screen: NSScreen) {
        guard let window = host.view.window, window.isVisible else { return }
        let menu = max(30, NSStatusBar.system.thickness, screen.safeAreaInsets.top)
        let safe = PanelPlacement.frame(size: window.frame.size, anchorX: anchorX,
                                        screen: screen.frame, visible: screen.visibleFrame,
                                        menuHeight: menu)
        guard safe.size == window.frame.size else { closeImmediately(); return }
        if !screen.visibleFrame.contains(window.frame) || window.frame.maxY > safe.maxY {
            window.setFrame(safe, display: true, animate: false)
        }
    }
}
