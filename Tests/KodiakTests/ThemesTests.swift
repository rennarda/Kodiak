import Foundation
import Testing
@testable import Kodiak

@Suite("Themes")
struct ThemesTests {
    @Test("resolve(\"bear\") returns CSS containing Bear-specific tokens")
    func resolveBear() throws {
        let css = try Themes.resolve(theme: "bear", themePath: nil)
        // The Bear theme is identified by its accent (Bear red) and its
        // tag-marker selector, neither of which appear in the minimal theme.
        #expect(css.contains("--accent: #DD4C4F"))
        #expect(css.contains(".tag-marker"))
        #expect(css.contains("@media (prefers-color-scheme: dark)"))
        #expect(css.contains(".site-page--standalone .page-main"))
        #expect(css.contains(".site-page--standalone .page-article > h1 + p"))
        #expect(css.contains(".site-page--index .site-pinned"))
        #expect(css.contains(".site-page--index .site-pinned {\n  max-width: 100%;"))
        #expect(css.contains(".site-page--index .site-pinned > h2:first-child"))
        #expect(!css.contains(".site-page--index .site-pinned > h1:first-child"))
        #expect(css.contains(".site-page--index .index-main"))
        #expect(!css.contains(".site-page--index .post-list-heading"))
        #expect(css.contains(".site-page--index .post-list"))
        #expect(css.contains(".site-page--index .tag-index"))
    }

    @Test("resolve(\"minimal\") returns CSS containing minimal-specific tokens")
    func resolveMinimal() throws {
        let css = try Themes.resolve(theme: "minimal", themePath: nil)
        // The minimal theme uses --link-color (Bear theme uses --accent).
        #expect(css.contains("--link-color: #0a58ca"))
        // …and doesn't bother with prefers-color-scheme.
        #expect(!css.contains("@media (prefers-color-scheme: dark)"))
        #expect(!css.contains(".post-list-heading"))
        #expect(!css.contains(".site-page--standalone .page-main"))
    }

    @Test("bundled themes fade pinned tile images in on hover behind a half-opacity overlay")
    func bundledThemesFadePinnedTileImagesOnHover() throws {
        for theme in ["bear", "minimal"] {
            let css = try Themes.resolve(theme: theme, themePath: nil)
            #expect(css.contains("background-image: var(--tile-background);"))
            #expect(css.contains(".pinned-page-tile.has-background::after"))
            #expect(css.contains("opacity: 0;"))
            #expect(css.contains(".pinned-page-tile.has-background:hover::after"))
            #expect(css.contains("opacity: 1;"))
            #expect(css.contains("rgba(0, 0, 0, 0.5)"))
        }
    }

    @Test("bundled themes tint the full post row link on hover")
    func bundledThemesTintFullPostRowOnHover() throws {
        for theme in ["bear", "minimal"] {
            let css = try Themes.resolve(theme: theme, themePath: nil)
            #expect(css.contains(".post-list > li a {"))
            #expect(css.contains("padding:"))
            #expect(css.contains(".post-list > li a:hover"))
            #expect(css.contains("background:"))
        }
    }

    @Test("resolve with themePath returns the file's contents")
    func resolveCustomPath() throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("kodiak-themes-\(UUID().uuidString).css")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let custom = "/* my custom theme */\nbody { color: hotpink; }\n"
        try custom.write(to: scratch, atomically: true, encoding: .utf8)

        let resolved = try Themes.resolve(theme: "bear", themePath: scratch)
        #expect(resolved == custom)
        // Bundled CSS should NOT have been emitted in this branch.
        #expect(!resolved.contains("--accent"))
    }

    @Test("unknown bundled theme throws ConfigError.unknownTheme")
    func unknownThemeThrows() {
        do {
            _ = try Themes.resolve(theme: "neon", themePath: nil)
            Issue.record("expected unknownTheme error")
        } catch let error as ConfigError {
            guard case .unknownTheme(let name) = error else {
                Issue.record("expected unknownTheme, got \(error)")
                return
            }
            #expect(name == "neon")
        } catch {
            Issue.record("unexpected error type: \(error)")
        }
    }

    @Test("missing theme_path file throws ConfigError.themeFileNotFound")
    func missingThemeFileThrows() {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("definitely-does-not-exist-\(UUID().uuidString).css")
        do {
            _ = try Themes.resolve(theme: "bear", themePath: missing)
            Issue.record("expected themeFileNotFound error")
        } catch let error as ConfigError {
            guard case .themeFileNotFound = error else {
                Issue.record("expected themeFileNotFound, got \(error)")
                return
            }
        } catch {
            Issue.record("unexpected error type: \(error)")
        }
    }
}
