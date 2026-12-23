import AppKit

/// Borderless panels on some macOS builds expose only a bottom-corner native
/// grip. Provide standard resize cursors and an explicit AppKit event path
/// along the entire perimeter, without covering interactive inner content.
@MainActor enum MacQuickResizeEdge: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    private var movesLeft: Bool { [.topLeft, .left, .bottomLeft].contains(self) }
    private var movesRight: Bool { [.topRight, .right, .bottomRight].contains(self) }
    private var movesTop: Bool { [.topLeft, .top, .topRight].contains(self) }
    private var movesBottom: Bool { [.bottomLeft, .bottom, .bottomRight].contains(self) }
    private static let edgeWidth: CGFloat = 9
    private static let cornerWidth: CGFloat = 18

    static func regions(in bounds: NSRect) -> [(MacQuickResizeEdge, NSRect)] {
        let w = min(edgeWidth, bounds.width / 2, bounds.height / 2)
        let c = min(cornerWidth, bounds.width / 2, bounds.height / 2)
        return [
            (.topLeft, NSRect(x: bounds.minX, y: bounds.maxY-c, width: c, height: c)),
            (.topRight, NSRect(x: bounds.maxX-c, y: bounds.maxY-c, width: c, height: c)),
            (.bottomLeft, NSRect(x: bounds.minX, y: bounds.minY, width: c, height: c)),
            (.bottomRight, NSRect(x: bounds.maxX-c, y: bounds.minY, width: c, height: c)),
            (.top, NSRect(x: bounds.minX+c, y: bounds.maxY-w, width: max(0,bounds.width-2*c), height: w)),
            (.bottom, NSRect(x: bounds.minX+c, y: bounds.minY, width: max(0,bounds.width-2*c), height: w)),
            (.left, NSRect(x: bounds.minX, y: bounds.minY+c, width: w, height: max(0,bounds.height-2*c))),
            (.right, NSRect(x: bounds.maxX-w, y: bounds.minY+c, width: w, height: max(0,bounds.height-2*c)))
        ]
    }

    static func hit(_ point: NSPoint, in bounds: NSRect) -> Self? {
        regions(in: bounds).first { $0.1.contains(point) }?.0
    }

    var cursor: NSCursor {
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition
            switch self {
            case .topLeft: position = .topLeft
            case .top: position = .top
            case .topRight: position = .topRight
            case .right: position = .right
            case .bottomRight: position = .bottomRight
            case .bottom: position = .bottom
            case .bottomLeft: position = .bottomLeft
            case .left: position = .left
            }
            return .frameResize(position: position, directions: .all)
        }
        if movesTop || movesBottom { return movesLeft || movesRight ? .crosshair : .resizeUpDown }
        return .resizeLeftRight
    }

    /// The opposing edge stays fixed. At a screen edge, dragging inward is
    /// still possible; dragging outward stops at the available work area.
    func frame(from start: NSRect, delta: NSPoint, minimum: NSSize, visible: NSRect) -> NSRect {
        let minW = min(visible.width, minimum.width), minH = min(visible.height, minimum.height)
        var left = start.minX, right = start.maxX, bottom = start.minY, top = start.maxY
        if movesLeft { left = max(visible.minX, min(start.maxX-minW, start.minX+delta.x)) }
        if movesRight { right = min(visible.maxX, max(start.minX+minW, start.maxX+delta.x)) }
        if movesBottom { bottom = max(visible.minY, min(start.maxY-minH, start.minY+delta.y)) }
        if movesTop { top = min(visible.maxY, max(start.minY+minH, start.maxY+delta.y)) }
        return NSRect(x: left, y: bottom, width: right-left, height: top-bottom)
    }
}

/// Dispatch the edge mouse-down before a SwiftUI text editor or title drag
/// area can consume it. Exposed as a separate AppKit panel for isolated
/// event-dispatch tests using synthetic window-local NSEvents.
@MainActor final class MacQuickResizeWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var resizeEdge: ((MacQuickResizeEdge, NSEvent) -> Void)?

    @discardableResult func handleResizeMouseDown(_ event: NSEvent) -> Bool {
        guard event.type == .leftMouseDown, let contentView, let resizeEdge else { return false }
        let point = contentView.convert(event.locationInWindow, from: nil)
        guard let edge = MacQuickResizeEdge.hit(point, in: contentView.bounds) else { return false }
        resizeEdge(edge, event)
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        if handleResizeMouseDown(event) { return }
        super.sendEvent(event)
    }

    /// Track the title drag in screen coordinates. A click alone never changes
    /// the frame; a moving panel cannot feed its new local origin back into
    /// the pointer delta (borderless nonactivating panels can jump with performDrag).
    @discardableResult func trackTitleDrag(start event: NSEvent,
            next: (() -> NSEvent?)? = nil, pointer: (() -> NSPoint)? = nil,
            cancelled: () -> Bool = { false }) -> Bool {
        let initialFrame = frame
        let startPoint = pointer?() ?? convertPoint(toScreen: event.locationInWindow)
        let read = next ?? {
            while true {
                if let event = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp],
                                              until: Date(timeIntervalSinceNow: 0.25),
                                              inMode: .eventTracking, dequeue: true) { return event }
                if NSEvent.pressedMouseButtons & 1 == 0 { return nil }
            }
        }
        var dragged = false
        if next == nil { NSCursor.closedHand.set() }
        defer { if next == nil { NSCursor.openHand.set() } }
        while !cancelled(), let update = read() {
            if update.type == .leftMouseUp { break }
            guard update.type == .leftMouseDragged else { continue }
            let point = pointer?() ?? (next == nil ? NSEvent.mouseLocation : convertPoint(toScreen: update.locationInWindow))
            let dx = point.x - startPoint.x, dy = point.y - startPoint.y
            guard dx.isFinite, dy.isFinite, dragged || abs(dx) > 2 || abs(dy) > 2 else { continue }
            dragged = true
            let origin = NSPoint(x: initialFrame.minX + dx, y: initialFrame.minY + dy)
            if frame.origin != origin { setFrameOrigin(origin) }
        }
        return dragged
    }

    /// Track a local mouse gesture, without any system-wide event tap or
    /// accessibility permission. The optional event reader is for window
    /// event integration tests; production consumes this app's event queue.
    func trackResize(_ edge: MacQuickResizeEdge, start event: NSEvent,
                     minimum: NSSize, visible: NSRect,
                     next: (() -> NSEvent?)? = nil,
                     cancelled: () -> Bool = { false }) {
        let original = frame
        let origin = convertPoint(toScreen: event.locationInWindow)
        if next == nil { edge.cursor.set() }
        let read = next ?? {
            while true {
                if let event = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp],
                                              until: Date(timeIntervalSinceNow: 0.25),
                                              inMode: .eventTracking, dequeue: true) { return event }
                if NSEvent.pressedMouseButtons & 1 == 0 { return nil }
            }
        }
        while !cancelled(), let update = read() {
            if update.type == .leftMouseUp { break }
            guard update.type == .leftMouseDragged else { continue }
            let point = next == nil ? NSEvent.mouseLocation : convertPoint(toScreen: update.locationInWindow)
            let nextFrame = edge.frame(from: original,
                delta: NSPoint(x: point.x-origin.x, y: point.y-origin.y),
                minimum: minimum, visible: visible)
            if frame != nextFrame { setFrame(nextFrame, display: true, animate: false) }
        }
    }
}

@MainActor final class MacQuickResizeSurface: NSView {
    private var resizeTrackingAreas: [NSTrackingArea] = []
    private var hoveredEdge: MacQuickResizeEdge?
    init(content: NSView) {
        super.init(frame: content.frame)
        // Rounded material paints most of the panel; a faint backing keeps
        // the rounded corner's inner pixels hittable on nonopaque windows.
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.035).cgColor
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
    }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if MacQuickResizeEdge.hit(local, in: bounds) != nil { return self }
        return super.hitTest(point)
    }
    override func mouseDown(with event: NSEvent) {
        if let panel = window as? MacQuickResizeWindow, panel.handleResizeMouseDown(event) { return }
        super.mouseDown(with: event)
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        for (edge, rect) in MacQuickResizeEdge.regions(in: bounds) where !rect.isEmpty {
            addCursorRect(rect, cursor: edge.cursor)
        }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in resizeTrackingAreas { removeTrackingArea(area) }
        resizeTrackingAreas = MacQuickResizeEdge.regions(in: bounds).compactMap { _, rect in
            guard !rect.isEmpty else { return nil }
            // cursorUpdate is not supported with activeAlways. Selected-text
            // panels deliberately leave the source app active, so explicitly
            // handle local mouse-enter/move events, never global mouse events.
            let area = NSTrackingArea(rect: rect, options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            return area
        }
    }
    private func updateResizeCursor(_ event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let edge = MacQuickResizeEdge.hit(local, in: bounds)
        if let edge {
            edge.cursor.set()
        } else if hoveredEdge != nil && bounds.contains(local) {
            NSCursor.arrow.set()
        }
        // On leaving the panel altogether, let the foreground application
        // supply its own cursor instead of overriding its cursor.
        hoveredEdge = edge
    }
    override func mouseEntered(with event: NSEvent) { updateResizeCursor(event) }
    override func mouseMoved(with event: NSEvent) { updateResizeCursor(event) }
    override func mouseExited(with event: NSEvent) { updateResizeCursor(event) }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        window?.invalidateCursorRects(for: self)
        updateTrackingAreas()
    }
}
