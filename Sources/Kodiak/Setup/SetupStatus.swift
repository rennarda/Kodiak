import Foundation

public enum SetupItemState: Equatable, Sendable {
    case complete(String)
    case missing(String)
    case warning(String)
    case checking(String)
    case unknown(String)

    public var isComplete: Bool {
        if case .complete = self {
            return true
        }
        return false
    }

    public var message: String {
        switch self {
        case .complete(let message),
             .missing(let message),
             .warning(let message),
             .checking(let message),
             .unknown(let message):
            return message
        }
    }
}

public struct SetupCommand: Equatable, Sendable {
    public let title: String
    public let command: String

    public init(title: String, command: String) {
        self.title = title
        self.command = command
    }
}

public enum SetupCommands {
    public static let pagesProjectValidationMessage =
        "Use lowercase letters, digits, and hyphens, with no leading or trailing hyphen."

    public static let installWrangler = SetupCommand(
        title: "Install Wrangler",
        command: "brew install cloudflare-wrangler"
    )

    public static let loginWrangler = SetupCommand(
        title: "Log in to Cloudflare",
        command: "wrangler login"
    )

    public static let checkWranglerVersion = SetupCommand(
        title: "Check Wrangler version",
        command: "wrangler --version"
    )

    public static let checkWranglerLogin = SetupCommand(
        title: "Check Wrangler login",
        command: "wrangler whoami"
    )

    public static func validatedPagesProjectName(_ projectName: String) -> String? {
        let trimmed = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.first != "-", trimmed.last != "-" else { return nil }

        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
        guard trimmed.allSatisfy({ allowed.contains($0) }) else { return nil }
        return trimmed
    }

    public static func createPagesProject(projectName: String) -> SetupCommand? {
        guard let validatedName = validatedPagesProjectName(projectName) else {
            return nil
        }
        return SetupCommand(
            title: "Create Cloudflare Pages project",
            command: "wrangler pages project create \(validatedName) --production-branch main"
        )
    }
}

public struct SetupStatus: Equatable, Sendable {
    public let bear: SetupItemState
    public let outputFolder: SetupItemState
    public let configuration: SetupItemState
    public let wrangler: SetupItemState
    public let cloudflareLogin: SetupItemState
    public let pagesProject: SetupItemState

    public init(
        bear: SetupItemState,
        outputFolder: SetupItemState,
        configuration: SetupItemState,
        wrangler: SetupItemState,
        cloudflareLogin: SetupItemState,
        pagesProject: SetupItemState
    ) {
        self.bear = bear
        self.outputFolder = outputFolder
        self.configuration = configuration
        self.wrangler = wrangler
        self.cloudflareLogin = cloudflareLogin
        self.pagesProject = pagesProject
    }

    public var isComplete: Bool {
        bear.isComplete &&
        outputFolder.isComplete &&
        configuration.isComplete &&
        wrangler.isComplete &&
        cloudflareLogin.isComplete &&
        pagesProject.isComplete
    }

    public static let checking = SetupStatus(
        bear: .checking("Checking Bear"),
        outputFolder: .checking("Checking output folder"),
        configuration: .checking("Checking blog configuration"),
        wrangler: .checking("Checking Wrangler"),
        cloudflareLogin: .checking("Checking Cloudflare login"),
        pagesProject: .checking("Checking Pages project")
    )
}
