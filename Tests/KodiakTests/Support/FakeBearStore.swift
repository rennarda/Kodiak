import Foundation
@testable import Kodiak

/// In-memory `BearStoreProtocol` for tests.
///
/// Holds an injected list of notes and a `noteID → attachments` map. The
/// `search(tag:)` filter mirrors the contract of the real store: a search for
/// `"blog"` matches both the exact tag and any descendant tag such as
/// `"blog/swift"`.
///
/// This type is not `Sendable` — tests construct one per scenario and use it
/// from a single task. The conformance is marked `@unchecked Sendable` so it
/// can be passed across `await` boundaries inside a test.
final class FakeBearStore: BearStoreProtocol, @unchecked Sendable {
    var notes: [BearNote]
    var attachmentsByNoteID: [String: [BearAttachmentRef]]

    init(notes: [BearNote] = [], attachments: [String: [BearAttachmentRef]] = [:]) {
        self.notes = notes
        self.attachmentsByNoteID = attachments
    }

    func search(tag: String) async throws -> [BearNote] {
        // Exact match OR descendant match: "blog" must match "blog/swift" but
        // NOT "bloggable", hence the explicit `"/"` prefix check.
        notes.filter { note in
            note.tags.contains { candidate in
                candidate == tag || candidate.hasPrefix("\(tag)/")
            }
        }
    }

    func attachments(noteID: String) async throws -> [BearAttachmentRef] {
        attachmentsByNoteID[noteID] ?? []
    }

    func listSummaries(tag: String) async throws -> [BearNoteSummary] {
        let matching = try await search(tag: tag)
        return matching.map { note in
            BearNoteSummary(
                id: note.id,
                title: note.title,
                modificationDate: note.modificationDate,
                tags: note.tags
            )
        }
    }

    func note(id: String) async throws -> BearNote {
        guard let note = notes.first(where: { $0.id == id }) else {
            throw BearStoreError.decodingFailed("FakeBearStore: no note with id \(id)")
        }
        return note
    }
}
