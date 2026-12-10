import AppKit
import SwiftUI

/// Opens a visual in its own resizable window, kept until the owner closes it.
@MainActor
enum VisualWindows {
    private static var open: [NSWindow] = []

    static func open(_ visual: AssistantVisual) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
        )
        window.title = visual.title.isEmpty ? "Table" : visual.title
        window.contentView = NSHostingView(rootView: VisualDetail(visual: visual))
        window.isReleasedWhenClosed = false
        window.cascadeTopLeft(from: open.last.map { NSPoint(x: $0.frame.minX, y: $0.frame.maxY) } ?? .zero)
        if open.isEmpty { window.center() }
        open.append(window)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { note in
            MainActor.assumeIsolated { open.removeAll { $0 === note.object as? NSWindow } }
        }
        window.makeKeyAndOrderFront(nil)
    }
}
