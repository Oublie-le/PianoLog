import AppKit
import SwiftUI

final class StudioWindow: NSWindow {
    static let normalSize = NSSize(width:1220, height:790)
    static let smallSize = NSSize(width:990, height:656)

    init(_ studio: Studio, size: NSSize = StudioWindow.normalSize) {
        super.init(contentRect: NSRect(origin:.zero, size:size),
                   styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],
                   backing:.buffered, defer:false)
        title = "PianoLog"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        appearance = NSAppearance(named:.darkAqua)
        backgroundColor = NSColor(Ink.base)
        let view = NSHostingView(rootView: StudioView(studio:studio))
        view.sizingOptions = []
        view.safeAreaRegions = []
        contentView = view
        minSize = Self.smallSize
        setFrame(NSRect(origin:.zero,size:size),display:false)
        center()
        positionControls()
    }

    override func layoutIfNeeded() {
        super.layoutIfNeeded()
        positionControls()
    }

    private func positionControls() {
        if styleMask.contains(.fullScreen) { return }
        guard let close = standardWindowButton(.closeButton),
              let strip = close.superview, let holder = strip.superview else { return }
        let h = CGFloat(28)
        if abs(holder.frame.height - h) > 0.5 {
            var bounds = holder.frame
            bounds.origin.y += bounds.size.height - h
            bounds.size.height = h
            holder.frame = bounds
        }
        for (i, name) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
            guard let button = standardWindowButton(name) else { continue }
            button.setFrameOrigin(.init(x: 15 + 20 * CGFloat(i), y: round((strip.bounds.height - button.frame.height) / 2)))
        }
    }
}

// Only unused space in the header moves the window. Global background dragging
// competes with the piano keys, the timeline and the volume slider.
struct HeaderDrag: NSViewRepresentable {
    final class Grip: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil) }
            else { window?.performDrag(with:event) }
        }
    }
    func makeNSView(context:Context) -> Grip { Grip() }
    func updateNSView(_ nsView:Grip,context:Context) {}
}
