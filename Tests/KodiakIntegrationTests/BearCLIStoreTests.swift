import Foundation
import Testing
@testable import Kodiak

/// Integration tests that talk to the real `bearcli` binary in the local
/// Bear.app install. The suite is gated on the `KODIAK_INTEGRATION=1`
/// environment variable so a default `swift test` run on CI (or a machine
/// without Bear) skips it entirely.
@Suite(.disabled(if: ProcessInfo.processInfo.environment["KODIAK_INTEGRATION"] != "1"))
struct BearCLIStoreTests {
    @Test("search returns notes tagged #blog without throwing")
    func searchReturnsBlogNotes() async throws {
        let store = BearCLIStore()
        let notes = try await store.search(tag: "blog")
        // We can't assert specific content (it depends on what the developer
        // running the suite has in Bear), but every returned row must be
        // well-formed.
        for note in notes {
            #expect(!note.id.isEmpty)
            #expect(!note.title.isEmpty)
        }
    }

    @Test("bearcliNotFound is thrown when the executable is missing")
    func bearcliNotFoundWhenAbsent() async throws {
        let store = BearCLIStore(
            executableURL: URL(fileURLWithPath: "/tmp/this-binary-does-not-exist-kodiak")
        )
        await #expect(throws: BearStoreError.self) {
            _ = try await store.search(tag: "blog")
        }
    }
}
