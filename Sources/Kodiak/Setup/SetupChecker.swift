import Foundation

public struct SetupInputs: Sendable {
    public let outputFolderPath: String?
    public let cloudflarePagesProject: String

    public init(outputFolderPath: String?, cloudflarePagesProject: String) {
        self.outputFolderPath = outputFolderPath
        self.cloudflarePagesProject = cloudflarePagesProject
    }
}

public struct SetupChecker: Sendable {
    private let commandChecker: any CommandChecking
    private let fileExists: @Sendable (String) -> Bool
    private let configurationCheck: @Sendable () async -> SetupItemState

    public init(
        commandChecker: any CommandChecking = ShellCommandChecker(),
        fileExists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        configurationCheck: @escaping @Sendable () async -> SetupItemState
    ) {
        self.commandChecker = commandChecker
        self.fileExists = fileExists
        self.configurationCheck = configurationCheck
    }

    public func check(_ inputs: SetupInputs) async -> SetupStatus {
        async let configuration = configurationCheck()
        async let wrangler = checkWrangler()
        async let login = checkCloudflareLogin()

        return await SetupStatus(
            bear: checkBear(),
            outputFolder: checkOutputFolder(inputs.outputFolderPath),
            configuration: configuration,
            wrangler: wrangler,
            cloudflareLogin: login,
            pagesProject: checkPagesProject(inputs.cloudflarePagesProject)
        )
    }

    private func checkBear() -> SetupItemState {
        let path = "/Applications/Bear.app/Contents/MacOS/bearcli"
        return fileExists(path)
            ? .complete("Bear CLI found")
            : .missing("Install Bear, then reopen Kodiak")
    }

    private func checkOutputFolder(_ path: String?) -> SetupItemState {
        guard let path, !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .missing("Choose an output folder")
        }

        return .complete(path)
    }

    private func checkWrangler() async -> SetupItemState {
        let result = await commandChecker.run(SetupCommands.checkWranglerVersion.command)
        if result.succeeded {
            return .complete("Wrangler installed")
        }

        return .missing("Install Wrangler")
    }

    private func checkCloudflareLogin() async -> SetupItemState {
        let result = await commandChecker.run(SetupCommands.checkWranglerLogin.command)
        if result.succeeded {
            return .complete("Logged in to Cloudflare")
        }

        return .missing("Log in to Cloudflare")
    }

    private func checkPagesProject(_ projectName: String) -> SetupItemState {
        let trimmed = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .missing("Enter a Cloudflare Pages project name")
        }
        guard let validatedName = SetupCommands.validatedPagesProjectName(projectName) else {
            return .warning(SetupCommands.pagesProjectValidationMessage)
        }
        return .complete(validatedName)
    }
}
