import AppKit
import SwiftUI

@MainActor
final class SetupWindowPresenter {
    static let shared = SetupWindowPresenter()

    private var window: NSWindow?
    private var windowDelegate: WindowDelegate?

    private init() {}

    func show(controller: AppController, settings: AppSettings) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hostingController = NSHostingController(
            rootView: SetupView(controller: controller, settings: settings)
        )
        let newWindow = NSWindow(contentViewController: hostingController)
        newWindow.title = "Kodiak Setup"
        newWindow.styleMask = [.titled, .closable, .miniaturizable]
        newWindow.isReleasedWhenClosed = false
        newWindow.center()
        let delegate = WindowDelegate { [weak self] in
            self?.window = nil
            self?.windowDelegate = nil
        }
        windowDelegate = delegate
        newWindow.delegate = delegate
        window = newWindow
        newWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

private final class WindowDelegate: NSObject, NSWindowDelegate {
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func windowWillClose(_ notification: Notification) {
        onClose()
    }
}
