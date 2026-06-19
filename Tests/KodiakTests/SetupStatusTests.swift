import Kodiak
import Testing

@Test("wrangler setup commands are exact")
func wranglerSetupCommandsAreExact() {
    #expect(SetupCommands.installWrangler.command == "brew install cloudflare-wrangler")
    #expect(SetupCommands.loginWrangler.command == "wrangler login")
    #expect(SetupCommands.checkWranglerVersion.command == "wrangler --version")
    #expect(SetupCommands.checkWranglerLogin.command == "wrangler whoami")
    #expect(
        SetupCommands.createPagesProject(projectName: "my-blog")?.command ==
        "wrangler pages project create my-blog --production-branch main"
    )
}

@Test("project command trims whitespace")
func projectCommandTrimsWhitespace() {
    #expect(
        SetupCommands.createPagesProject(projectName: "  my-blog  ")?.command ==
        "wrangler pages project create my-blog --production-branch main"
    )
}

@Test("project command rejects shell metacharacters")
func projectCommandRejectsShellMetacharacters() {
    #expect(SetupCommands.createPagesProject(projectName: "my-blog; rm -rf /") == nil)
}

@Test("project command rejects spaces")
func projectCommandRejectsSpaces() {
    #expect(SetupCommands.createPagesProject(projectName: "my blog") == nil)
}

@Test("project command rejects leading and trailing hyphens")
func projectCommandRejectsLeadingAndTrailingHyphens() {
    #expect(SetupCommands.createPagesProject(projectName: "-my-blog") == nil)
    #expect(SetupCommands.createPagesProject(projectName: "my-blog-") == nil)
}

@Test("setup status completeness requires all required items")
func setupStatusCompletenessRequiresRequiredItems() {
    let complete = SetupStatus(
        bear: .complete("Bear CLI found"),
        outputFolder: .complete("/tmp/site"),
        configuration: .complete("Configuration loaded"),
        wrangler: .complete("wrangler 3.0.0"),
        cloudflareLogin: .complete("Logged in"),
        pagesProject: .complete("my-blog")
    )
    #expect(complete.isComplete)

    let missingProject = SetupStatus(
        bear: .complete("Bear CLI found"),
        outputFolder: .complete("/tmp/site"),
        configuration: .complete("Configuration loaded"),
        wrangler: .complete("wrangler 3.0.0"),
        cloudflareLogin: .complete("Logged in"),
        pagesProject: .missing("Enter a Cloudflare Pages project name")
    )
    #expect(!missingProject.isComplete)
}
