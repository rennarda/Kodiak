import Kodiak
import Foundation
import Testing

private struct FakeCommandChecker: CommandChecking {
    var results: [String: CommandCheckResult]

    func run(_ command: String) async -> CommandCheckResult {
        results[command] ?? CommandCheckResult(exitCode: 127, stdout: "", stderr: "missing")
    }
}

@Test("setup checker maps successful command checks to complete")
func setupCheckerMapsSuccessToComplete() async {
    let checker = SetupChecker(
        commandChecker: FakeCommandChecker(results: [
            "wrangler --version": CommandCheckResult(exitCode: 0, stdout: "wrangler 4.1.0", stderr: ""),
            "wrangler whoami": CommandCheckResult(exitCode: 0, stdout: "user@example.com", stderr: "")
        ]),
        fileExists: { _ in true },
        configurationCheck: { .complete("Configuration loaded") }
    )

    let status = await checker.check(
        SetupInputs(outputFolderPath: "/tmp/site", cloudflarePagesProject: "my-blog")
    )

    #expect(status.bear == .complete("Bear CLI found"))
    #expect(status.outputFolder == .complete("/tmp/site"))
    #expect(status.configuration == .complete("Configuration loaded"))
    #expect(status.wrangler == .complete("Wrangler installed"))
    #expect(status.cloudflareLogin == .complete("Logged in to Cloudflare"))
    #expect(status.pagesProject == .complete("my-blog"))
    #expect(status.isComplete)
}

@Test("setup checker reports missing wrangler and login")
func setupCheckerReportsMissingWranglerAndLogin() async {
    let checker = SetupChecker(
        commandChecker: FakeCommandChecker(results: [
            "wrangler --version": CommandCheckResult(exitCode: 127, stdout: "", stderr: "command not found"),
            "wrangler whoami": CommandCheckResult(exitCode: 1, stdout: "", stderr: "not logged in")
        ]),
        fileExists: { path in path.hasSuffix("bearcli") },
        configurationCheck: { .missing("Create a #blog/configuration note") }
    )

    let status = await checker.check(
        SetupInputs(outputFolderPath: nil, cloudflarePagesProject: "")
    )

    #expect(status.bear == .complete("Bear CLI found"))
    #expect(status.outputFolder == .missing("Choose an output folder"))
    #expect(status.configuration == .missing("Create a #blog/configuration note"))
    #expect(status.wrangler == .missing("Install Wrangler"))
    #expect(status.cloudflareLogin == .missing("Log in to Cloudflare"))
    #expect(status.pagesProject == .missing("Enter a Cloudflare Pages project name"))
    #expect(!status.isComplete)
}

@Test("setup checker reports invalid pages project names")
func setupCheckerReportsInvalidPagesProjectNames() async {
    let checker = SetupChecker(
        commandChecker: FakeCommandChecker(results: [:]),
        fileExists: { _ in true },
        configurationCheck: { .complete("Configuration loaded") }
    )

    let status = await checker.check(
        SetupInputs(outputFolderPath: "/tmp/site", cloudflarePagesProject: "my blog")
    )

    #expect(status.outputFolder == .complete("/tmp/site"))
    #expect(status.pagesProject == .warning(SetupCommands.pagesProjectValidationMessage))
    #expect(!status.isComplete)
}
