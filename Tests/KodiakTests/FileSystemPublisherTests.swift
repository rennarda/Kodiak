import Foundation
import Testing
@testable import Kodiak

@Suite("FileSystemPublisher")
struct FileSystemPublisherTests {
    /// Each test runs against a fresh subdirectory of the system temp dir.
    /// Returned to the test as a tuple of `(root, cleanup)` so the body can
    /// `defer { cleanup() }` and still be valid under the structured-concurrency
    /// rules Swift Testing imposes.
    private static func makeTempRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("kodiak-fspub-\(UUID().uuidString)", isDirectory: true)
        // Don't create it ahead of time — exercising the publisher's own
        // directory-creation code is the point.
        return url
    }

    private static func removeTempRoot(_ url: URL) {
        // Best-effort cleanup. Failure here is non-fatal for the test result.
        try? FileManager.default.removeItem(at: url)
    }

    @Test("writes a text artifact and round-trips its contents")
    func writesTextArtifact() async throws {
        let root = try Self.makeTempRoot()
        defer { Self.removeTempRoot(root) }

        let publisher = FileSystemPublisher(rootDirectory: root)
        let artifact = SiteArtifact(
            path: "index.html",
            contents: .text("<html>hello</html>"),
            kind: .indexHTML
        )
        try await publisher.publish([artifact])

        let written = try String(
            contentsOf: root.appendingPathComponent("index.html"),
            encoding: .utf8
        )
        #expect(written == "<html>hello</html>")
    }

    @Test("writes a data artifact and round-trips its bytes")
    func writesDataArtifact() async throws {
        let root = try Self.makeTempRoot()
        defer { Self.removeTempRoot(root) }

        let payload = Data([0x00, 0x01, 0x02, 0xFE, 0xFF])
        let publisher = FileSystemPublisher(rootDirectory: root)
        let artifact = SiteArtifact(
            path: "posts/my-post/assets/blob.bin",
            contents: .data(payload),
            kind: .attachment(postID: "n1")
        )
        try await publisher.publish([artifact])

        let written = try Data(contentsOf: root.appendingPathComponent("posts/my-post/assets/blob.bin"))
        #expect(written == payload)
    }

    @Test("creates nested directories on demand")
    func createsNestedDirectories() async throws {
        let root = try Self.makeTempRoot()
        defer { Self.removeTempRoot(root) }

        let publisher = FileSystemPublisher(rootDirectory: root)
        let artifact = SiteArtifact(
            path: "posts/deeply/nested/path/index.html",
            contents: .text("nested"),
            kind: .postHTML(postID: "n1")
        )
        try await publisher.publish([artifact])

        let target = root.appendingPathComponent("posts/deeply/nested/path/index.html")
        #expect(FileManager.default.fileExists(atPath: target.path))
    }

    @Test("a second publish overwrites the previous contents at the same path")
    func overwritesExistingFiles() async throws {
        let root = try Self.makeTempRoot()
        defer { Self.removeTempRoot(root) }

        let publisher = FileSystemPublisher(rootDirectory: root)
        let path = "style.css"

        try await publisher.publish([
            SiteArtifact(path: path, contents: .text("body { color: red }"), kind: .stylesheet)
        ])
        try await publisher.publish([
            SiteArtifact(path: path, contents: .text("body { color: blue }"), kind: .stylesheet)
        ])

        let written = try String(
            contentsOf: root.appendingPathComponent(path),
            encoding: .utf8
        )
        #expect(written == "body { color: blue }")
    }

    @Test("a removal artifact deletes the path recursively")
    func removalArtifactDeletesPath() async throws {
        let root = try Self.makeTempRoot()
        defer { Self.removeTempRoot(root) }

        let publisher = FileSystemPublisher(rootDirectory: root)
        // Seed a fake post directory with an HTML file and an asset.
        try await publisher.publish([
            SiteArtifact(
                path: "posts/orphan/index.html",
                contents: .text("<html>old</html>"),
                kind: .postHTML(postID: "n1")
            ),
            SiteArtifact(
                path: "posts/orphan/assets/blob.bin",
                contents: .data(Data([0x01])),
                kind: .attachment(postID: "n1")
            ),
        ])

        // Now publish a removal of the whole directory.
        try await publisher.publish([
            SiteArtifact(
                path: "posts/orphan/",
                contents: .removal,
                kind: .deletion
            )
        ])

        let dir = root.appendingPathComponent("posts/orphan")
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    @Test("a removal artifact targeting a missing path is a no-op (not an error)")
    func removalOfMissingPathIsNoOp() async throws {
        let root = try Self.makeTempRoot()
        defer { Self.removeTempRoot(root) }

        let publisher = FileSystemPublisher(rootDirectory: root)
        // Should not throw.
        try await publisher.publish([
            SiteArtifact(
                path: "posts/never-existed/",
                contents: .removal,
                kind: .deletion
            )
        ])
    }

    @Test("ioFailed is thrown when the destination cannot be created")
    func ioFailedWhenDestinationInvalid() async throws {
        // Point the root at a path under an existing regular file — creating
        // a subdirectory there is guaranteed to fail with ENOTDIR.
        let parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("kodiak-fspub-blocker-\(UUID().uuidString)")
        try "not a directory".write(to: parent, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: parent) }

        let publisher = FileSystemPublisher(rootDirectory: parent)
        let artifact = SiteArtifact(
            path: "child.html",
            contents: .text("hello"),
            kind: .indexHTML
        )

        await #expect(throws: PublishError.self) {
            try await publisher.publish([artifact])
        }
    }
}
