import Foundation

/// One entry in the menu's Errors submenu. Captures what failed, when, and
/// keeps the full error text around so the user can copy it out for
/// diagnostics.
struct ErrorRecord: Identifiable, Equatable, Sendable {
    let id: UUID
    let date: Date
    /// One-line summary shown in the menu row.
    let summary: String
    /// Full, multi-line text appropriate to put on the pasteboard.
    let detail: String

    init(date: Date = Date(), summary: String, detail: String) {
        self.id = UUID()
        self.date = date
        self.summary = summary
        self.detail = detail
    }
}
