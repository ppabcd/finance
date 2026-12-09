import AppKit
import SwiftUI

/// The menu bar item and its popover: a quick glance at the month, with a way into the main window.
@MainActor
final class PopoverController: NSObject, ObservableObject, NSPopoverDelegate {
    /// Views render nothing while closed: no ledger stays in memory for the glance.
    @Published private(set) var isPresented = false
    @Published private(set) var presentationCount = 0

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()

    override init() {
        super.init()
        configureStatusButton()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
    }

    /// The popover is told its size up front. Left to work it out, it placed itself for a 320-point
    /// tall content, and the window then grew upward to fit the real one, past the top of the screen.
    func showContent<Content: View>(_ content: Content) {
        let host = NSHostingController(rootView: content)
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.contentSize = GlanceView.size
    }

    @objc func toggle() {
        if popover.isShown {
            dismiss()
        } else {
            present()
        }
    }

    func dismiss() {
        popover.performClose(nil)
    }

    /// A transient popover closes as soon as another window takes focus; system prompts (Touch ID)
    /// finish asynchronously, so it stays open until they do.
    func keepOpen<Outcome>(whileAwaiting action: () async -> Outcome) async -> Outcome {
        popover.behavior = .applicationDefined
        defer { popover.behavior = .transient }
        let outcome = await action()
        focusPopoverWindow()
        return outcome
    }

    func popoverDidClose(_ notification: Notification) {
        isPresented = false
    }

    private func present() {
        guard let button = statusItem.button else { return }
        isPresented = true
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        excludeFromScreenCapture()
        focusPopoverWindow()
        presentationCount += 1
    }

    private func focusPopoverWindow() {
        NSApp.activate(ignoringOtherApps: true)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// Transactions stay out of screenshots, screen recordings and screen sharing.
    private func excludeFromScreenCapture() {
        popover.contentViewController?.view.window?.sharingType = .none
    }

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(toggle)
        button.image = MenuBarIcon.image()
    }
}
