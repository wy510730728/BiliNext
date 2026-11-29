import AppKit
import SwiftUI

/// Shows or hides the floating sidebar with ⌘` in the main window. The drawer is view state
/// of the shell rather than a model command, so this watches key events instead of adding a
/// menu item, and leaves the key to sheets, popovers and other windows.
struct SidebarDrawerKeyMonitor: NSViewRepresentable {
    var enabled: Bool
    var action: @MainActor () -> Void

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.enabled = enabled
        view.action = action
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.enabled = enabled
        view.action = action
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) { view.stop() }

    final class MonitorView: NSView {
        var enabled = true
        var action: @MainActor () -> Void = {}
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.handles(event) else { return event }
                DispatchQueue.main.async { self.action() }
                return nil
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handles(_ event: NSEvent) -> Bool {
            // Layouts that type ` with Shift (such as JIS) still send ⌘` with Shift held.
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard enabled, !event.isARepeat, event.charactersIgnoringModifiers == "`",
                modifiers == .command || modifiers == [.command, .shift],
                let window, event.window === window, window.attachedSheet == nil
            else { return false }
            return true
        }
    }
}
