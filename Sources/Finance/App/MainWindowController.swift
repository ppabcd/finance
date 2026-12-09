import AppKit
import SwiftUI

/// The main window: resizable, remembers its frame, and kept (hidden) when closed so reopening
/// is instant. Its content is excluded from screen capture, like the popover.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private static let defaultSize = NSSize(width: 720, height: 560)
    private static let minimumSize = NSSize(width: 560, height: 420)

    private let objects: AppObjects
    private lazy var window = makeWindow()

    init(objects: AppObjects) {
        self.objects = objects
        super.init()
    }

    func show() {
        objects.navigation.isWindowOpen = true
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        objects.appLock.relockIfIdle()
        guard objects.appLock.isLocked else { return }
        Task { await objects.appLock.unlock() }
    }

    func windowWillClose(_ notification: Notification) {
        objects.navigation.isShowingSettings = false
        objects.navigation.isWindowOpen = false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        objects.appLock.relockIfIdle()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Finance"
        window.contentViewController = NSHostingController(
            rootView: MainView().modifier(AppEnvironment(objects: objects))
        )
        window.setContentSize(Self.defaultSize)
        window.contentMinSize = Self.minimumSize
        window.isReleasedWhenClosed = false
        window.sharingType = .none
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("FinanceMainWindow")
        return window
    }
}
