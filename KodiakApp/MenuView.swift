import AppKit
import Kodiak
import SwiftUI

/// The pull-down menu shown when the user clicks the menu-bar icon.
///
/// The layout is intentionally flat and dense (six action rows + a status
/// line + an errors submenu) — exactly the C-tier menu chosen during
/// brainstorming. Everything is bound to `AppController`; no state lives
/// here.
struct MenuView: View {
    @Bindable var controller: AppController
    @Bindable var settings: AppSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading) {
            statusLine
                .disabled(true)

            Divider()

            Button("Rebuild now") {
                Task { await controller.rebuildNow() }
            }
            .disabled(!canRebuild)

            Button(controller.isPublishing ? "Publishing…" : "Publish") {
                Task { await controller.publish() }
            }
            .disabled(!canPublish)
            .help("Deploy the output folder to Cloudflare Pages. Configure the project name in Setup...")

            Button("Reveal output folder", action: revealOutputFolder)
                .disabled(controller.lastRenderedOutputPath == nil)

            Button("Open site", action: openSite)
                .disabled(!siteHasIndex)

            if let url = controller.lastPublishedURL {
                Button("Open published site (\(url.host ?? "online"))") {
                    NSWorkspace.shared.open(url)
                }
            }

            Toggle("Paused", isOn: pauseBinding)

            Menu("Errors (\(controller.errorHistory.count))") {
                if controller.errorHistory.isEmpty {
                    Text("No errors").foregroundStyle(.secondary)
                } else {
                    ForEach(controller.errorHistory) { record in
                        Button("\(Self.timestamp(record.date))  \(record.summary)") {
                            copyToPasteboard(record.detail)
                        }
                        .help("Click to copy the full error text.")
                    }
                }
            }
            .disabled(controller.errorHistory.isEmpty)

            Divider()

            Button("Setup...") {
                SetupWindowPresenter.shared.show(controller: controller, settings: settings)
            }
            Button("Settings…") { openWindow(id: "settings") }
            Button("Quit Kodiak") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
    }

    // MARK: - Status line

    @ViewBuilder
    private var statusLine: some View {
        switch controller.status {
        case .unconfigured:
            Label("Setup required — choose an output folder", systemImage: "questionmark.circle")
        case .starting:
            Label("Starting…", systemImage: "ellipsis.circle")
        case .watching(let count, let when):
            Label(
                "Watching · \(count) post\(count == 1 ? "" : "s") · \(Self.timestamp(when))",
                systemImage: "checkmark.circle.fill"
            )
            .foregroundStyle(.green)
        case .error(let message):
            Label("Build failed — \(message)", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        case .paused:
            Label("Paused", systemImage: "pause.circle")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Bindings

    private var pauseBinding: Binding<Bool> {
        Binding(
            get: { controller.status == .paused },
            set: { controller.pause($0) }
        )
    }

    private var siteHasIndex: Bool {
        guard let path = controller.lastRenderedOutputPath else { return false }
        return FileManager.default.fileExists(
            atPath: URL(filePath: path, directoryHint: .isDirectory)
                .appendingPathComponent("index.html").path
        )
    }

    /// Rebuild requires a configured output folder and is disabled while a
    /// build is already underway (so the user can't queue up several at
    /// once). Pausing the watcher still allows a manual rebuild — useful
    /// when you've fixed an error and just want a fresh build without
    /// resuming the polling loop.
    private var canRebuild: Bool {
        guard controller.lastRenderedOutputPath != nil else { return false }
        if case .starting = controller.status { return false }
        return true
    }

    /// Publish needs three things: a Cloudflare project name set, an
    /// output folder configured, and no publish already in flight. We don't
    /// require the index.html to exist — the user might want to deploy an
    /// almost-empty folder for testing.
    private var canPublish: Bool {
        guard !controller.isPublishing else { return false }
        guard controller.lastRenderedOutputPath != nil else { return false }
        return SetupCommands.validatedPagesProjectName(settings.cloudflarePagesProject) != nil
    }

    // MARK: - Actions

    private func revealOutputFolder() {
        guard let path = controller.lastRenderedOutputPath else { return }
        NSWorkspace.shared.activateFileViewerSelecting(
            [URL(filePath: path, directoryHint: .isDirectory)]
        )
    }

    private func openSite() {
        guard let path = controller.lastRenderedOutputPath else { return }
        let index = URL(filePath: path, directoryHint: .isDirectory)
            .appendingPathComponent("index.html")
        NSWorkspace.shared.open(index)
    }

    private func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    // MARK: - Formatting

    private static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter.string(from: date)
    }
}
