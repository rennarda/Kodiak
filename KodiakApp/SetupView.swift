import AppKit
import Kodiak
import SwiftUI

struct SetupView: View {
    @Bindable var controller: AppController
    @Bindable var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome to Kodiak")
                        .font(.title2)
                        .bold()
                    Text("Run the missing Terminal commands yourself, then refresh this checklist.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Refresh") {
                    Task { await controller.refreshSetupStatus() }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                setupRow("Bear", state: controller.setupStatus.bear)
                setupRow("Output folder", state: controller.setupStatus.outputFolder) {
                    Button("Choose...") {
                        Task { await controller.chooseOutputFolder() }
                    }
                }
                setupRow("Blog configuration", state: controller.setupStatus.configuration)
                commandRow(
                    "Wrangler",
                    state: controller.setupStatus.wrangler,
                    command: SetupCommands.installWrangler
                )
                commandRow(
                    "Cloudflare login",
                    state: controller.setupStatus.cloudflareLogin,
                    command: SetupCommands.loginWrangler
                )
                pagesProjectRow
            }
        }
        .padding(20)
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            await controller.refreshSetupStatus()
        }
    }

    private var pagesProjectRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            setupRow("Pages project", state: controller.setupStatus.pagesProject)
            TextField("Cloudflare Pages project", text: Binding(
                get: { settings.cloudflarePagesProject },
                set: { settings.cloudflarePagesProject = $0 }
            ))
            .textFieldStyle(.roundedBorder)
            .onSubmit {
                Task { await controller.refreshSetupStatus() }
            }

            if !controller.setupStatus.pagesProject.isComplete {
                if trimmedPagesProjectName.isEmpty {
                    Text("Enter a project name to generate the create command.")
                        .foregroundStyle(.secondary)
                } else if let command = SetupCommands.createPagesProject(
                    projectName: trimmedPagesProjectName
                ) {
                    commandBox(command)
                } else {
                    Text(SetupCommands.pagesProjectValidationMessage)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private var trimmedPagesProjectName: String {
        settings.cloudflarePagesProject.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @ViewBuilder
    private func setupRow<Accessory: View>(
        _ title: String,
        state: SetupItemState,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: iconName(for: state))
                .foregroundStyle(iconColor(for: state))
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(state.message)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            accessory()
        }
        .padding(.vertical, 4)
    }

    private func setupRow(_ title: String, state: SetupItemState) -> some View {
        setupRow(title, state: state) {
            EmptyView()
        }
    }

    private func commandRow(_ title: String, state: SetupItemState, command: SetupCommand) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            setupRow(title, state: state)
            if !state.isComplete {
                commandBox(command)
            }
        }
    }

    private func commandBox(_ command: SetupCommand) -> some View {
        HStack(spacing: 8) {
            Text(command.command)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Copy") {
                copy(command.command)
            }
        }
        .padding(8)
        .background(Color(nsColor: .textBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color(nsColor: .separatorColor))
        )
    }

    private func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func iconName(for state: SetupItemState) -> String {
        switch state {
        case .complete: return "checkmark.circle.fill"
        case .missing: return "exclamationmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .checking: return "ellipsis.circle"
        case .unknown: return "questionmark.circle"
        }
    }

    private func iconColor(for state: SetupItemState) -> Color {
        switch state {
        case .complete: return .green
        case .missing: return .orange
        case .warning: return .yellow
        case .checking: return .secondary
        case .unknown: return .secondary
        }
    }
}
