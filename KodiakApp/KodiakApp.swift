import AppKit
import SwiftUI

/// Menu-bar entry point.
///
/// - `LSUIElement = true` in the build settings keeps the app out of the
///   Dock.
/// - `MenuBarExtra` provides the menu UI itself.
/// - The Settings sheet lives in a separate `Window` scene — `MenuBarExtra`
///   dismisses when the user clicks anywhere, so a true sheet attached to
///   the menu is unworkable. The "Settings…" menu item opens the window via
///   `openWindow(id:)`.
/// - `AppController.bootstrap()` runs once at launch from `App.init`; it
///   decides whether to auto-start the watch loop or wait for the user to
///   configure a folder.
@main
struct KodiakApp: App {
    @State private var settings: AppSettings
    @State private var controller: AppController

    init() {
        let initialSettings = AppSettings()
        _settings = State(initialValue: initialSettings)
        let initialController = AppController(settings: initialSettings)
        _controller = State(initialValue: initialController)

        Task { @MainActor in
            await initialController.bootstrap()
            if !initialController.setupIsComplete {
                SetupWindowPresenter.shared.show(
                    controller: initialController,
                    settings: initialSettings
                )
            }
        }

        // Make sure the app cleans up its security-scoped bookmark on quit.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                initialController.shutdown()
            }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(controller: controller, settings: settings)
        } label: {
            Image(nsImage: Self.menuBarIconImage)
        }
        .menuBarExtraStyle(.menu)

        Window("Kodiak Settings", id: "settings") {
            SettingsView(controller: controller, settings: settings)
                .onAppear { NSApp.activate(ignoringOtherApps: true) }
        }
        .windowResizability(.contentSize)
        .commandsRemoved()
    }

    private static let menuBarIconImage: NSImage = {
        let image = NSImage(named: "menuBarIcon") ?? NSImage()
        image.isTemplate = true
        image.size = NSSize(width: 18, height: 18)
        return image
    }()
}
