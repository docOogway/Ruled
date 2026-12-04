//
//  PaperZoom.swift
//  Ruled
//
//  Zoom and pan for the canvas. Zoom 1 means the page fits the window; at 1 or below the page is
//  always centred. Trackpad pinch and ⌘-scroll zoom around the pointer; scrolling pans while
//  zoomed in.
//

import SwiftUI
import AppKit

/// How the page is shown in the canvas area: zoom relative to "fit", and the offset of the page's
/// centre from the area's centre (in points).
struct CanvasViewport: Equatable {
    var zoom: CGFloat = 1
    var pan: CGSize = .zero

    static let zoomRange: ClosedRange<CGFloat> = 0.5...8

    /// Zooms to `newZoom` while the point at `anchor` (relative to the area's centre) stays put.
    func zoomed(to newZoom: CGFloat, around anchor: CGPoint) -> CanvasViewport {
        let z = min(max(newZoom, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        let ratio = z / zoom
        return CanvasViewport(zoom: z, pan: CGSize(width: anchor.x - (anchor.x - pan.width) * ratio,
                                                   height: anchor.y - (anchor.y - pan.height) * ratio))
    }

    /// Centred when the page fits; otherwise the page may move only until its edge reaches the
    /// middle of the area, so it can't be lost off-screen.
    func clamped(pageSize: CGSize) -> CanvasViewport {
        guard zoom > 1 else { return CanvasViewport(zoom: zoom, pan: .zero) }
        let maxX = max(0, pageSize.width / 2), maxY = max(0, pageSize.height / 2)
        return CanvasViewport(zoom: zoom, pan: CGSize(width: min(max(pan.width, -maxX), maxX),
                                                      height: min(max(pan.height, -maxY), maxY)))
    }
}

/// Watches scroll-wheel and pinch events over its area (and only there) without taking clicks.
/// The handler gets the event and the pointer position in the area (top-left origin) and returns
/// true if it used the event.
struct CanvasEventCatcher: NSViewRepresentable {
    var onEvent: (NSEvent, CGPoint) -> Bool

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onEvent = onEvent
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.onEvent = onEvent
    }

    final class CatcherView: NSView {
        var onEvent: ((NSEvent, CGPoint) -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                let p = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(p) else { return event }
                let topLeft = CGPoint(x: p.x, y: self.isFlipped ? p.y : self.bounds.height - p.y)
                return self.onEvent?(event, topLeft) == true ? nil : event
            }
        }

        // Clicks and drags go through to the canvas underneath.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}
