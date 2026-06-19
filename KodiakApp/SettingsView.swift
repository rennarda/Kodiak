import Kodiak
import SwiftUI

/// Settings sheet. Layout is a simple `Form`; new rows slot in here as the
/// app grows.
struct SettingsView: View {
    @Bindable var controller: AppController
    @Bindable var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Settings")
                .font(.title2)
                .bold()

            Form {
                LabeledContent("Output folder") {
                    HStack(spacing: 8) {
                        Text(settings.lastSuccessfulOutputPath ?? "Not configured")
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(settings.lastSuccessfulOutputPath == nil ? .secondary : .primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Choose…") {
                            Task { await controller.chooseOutputFolder() }
                        }
                    }
                }

                Section {
                    LabeledContent("Cloudflare Pages project") {
                        TextField("e.g. my-blog", text: Binding(
                            get: { settings.cloudflarePagesProject },
                            set: { settings.cloudflarePagesProject = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .help("The project name you created with `wrangler pages project create`. Use lowercase letters, digits, and hyphens only; when valid, the menu's 'Publish' command will deploy the output folder to https://<project>.pages.dev.")

                    Toggle("Auto-publish after each rebuild", isOn: Binding(
                        get: { settings.autoPublishOnBuild },
                        set: { settings.autoPublishOnBuild = $0 }
                    ))
                    .disabled(SetupCommands.validatedPagesProjectName(settings.cloudflarePagesProject) == nil)
                    .help("When on, every build that produces new artifacts (initial build at launch, or a watch-loop tick that picked up a Bear edit) automatically deploys to Cloudflare Pages. Bursty edits coalesce — at most one publish runs at a time, with one queued behind it.")
                }
            }

            HStack {
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}
