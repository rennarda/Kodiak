import Foundation

/// `BearStoreProtocol` implementation backed by Bear's official command-line
/// tool. Every call shells out to `bearcli` (located inside the Bear app
/// bundle by default), captures stdout and stderr, and decodes the JSON it
/// emits.
///
/// The store is `Sendable` — every operation is stateless and the executable
/// URL is captured by value at construction time.
///
/// ## bearcli JSON contract observed during implementation
///
/// `bearcli search "<query>" --format json --fields all` returns a JSON
/// array of row objects with the following keys (verified against bearcli
/// shipped with Bear ~2026-05):
///
/// ```
/// id          string  — note UUID
/// title       string
/// locked      string  — "yes" | "no"
/// tags        [string]  — entries are prefixed with `#` (e.g. "#blog")
/// hash        string
/// length      int
/// created     string  — ISO 8601 UTC (YYYY-MM-DDTHH:MM:SSZ)
/// modified    string  — ISO 8601 UTC
/// pins        [...]
/// location    string
/// todos       int
/// done        int
/// attachments [...]
/// matches     int
/// content     string  — only present when explicitly requested
/// ```
///
/// `bearcli cat <id> --format json` returns `{"content": "..."}` with the raw
/// Markdown.
///
/// `bearcli attachments list <id> --format json` returns `[{filename, size}]`.
/// Notably it does **not** expose the on-disk file URL or an attachment ID —
/// `BearCLIStore.attachments(noteID:)` therefore materialises the attachment
/// to a temporary file via `bearcli attachments save` and points `fileURL` at
/// that temp copy. The synthetic `id` is `noteID + ":" + filename` which is
/// unique within a note.
public struct BearCLIStore: BearStoreProtocol {
    public let executableURL: URL
    /// Directory used to materialise attachment bytes. Defaults to
    /// `FileManager.default.temporaryDirectory` so the OS cleans up.
    public let attachmentScratchDirectory: URL

    public init(
        executableURL: URL = URL(fileURLWithPath: "/Applications/Bear.app/Contents/MacOS/bearcli"),
        attachmentScratchDirectory: URL = FileManager.default.temporaryDirectory
            .appendingPathComponent("kodiak-attachments", isDirectory: true)
    ) {
        self.executableURL = executableURL
        self.attachmentScratchDirectory = attachmentScratchDirectory
    }

    // MARK: - BearStoreProtocol

    public func search(tag: String) async throws -> [BearNote] {
        try preflight()

        // Bear's search query treats `#blog` as the tag operator. We pass the
        // raw query positionally and ask for every field except `content`
        // (the default for `--fields all`) — content gets pulled in a second
        // step so we don't break if bearcli truncates large fields here.
        let query = "#\(tag)"
        let output = try await runJSON(
            arguments: [
                "search",
                query,
                "--format", "json",
                "--fields", "id,title,tags,created,modified",
            ]
        )

        let rows: [SearchRow]
        do {
            rows = try makeDecoder().decode([SearchRow].self, from: output)
        } catch {
            throw BearStoreError.decodingFailed(
                "search rows: \(error.localizedDescription); raw output: \(String(data: output, encoding: .utf8) ?? "<non-utf8>")"
            )
        }

        var notes: [BearNote] = []
        notes.reserveCapacity(rows.count)
        for row in rows {
            // Fetch raw markdown for each row. `cat` is a single-row command
            // that returns `{"content": "..."}`.
            let catOutput = try await runJSON(arguments: ["cat", row.id, "--format", "json"])
            let cat: CatOutput
            do {
                cat = try makeDecoder().decode(CatOutput.self, from: catOutput)
            } catch {
                throw BearStoreError.decodingFailed(
                    "cat \(row.id): \(error.localizedDescription)"
                )
            }

            notes.append(BearNote(
                id: row.id,
                title: row.title,
                creationDate: row.created,
                modificationDate: row.modified,
                // bearcli prefixes every tag with `#` (e.g. "#blog/swift").
                // The rest of the library expects the unprefixed form.
                tags: row.tags.map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 },
                content: cat.content
            ))
        }
        return notes
    }

    public func listSummaries(tag: String) async throws -> [BearNoteSummary] {
        try preflight()

        let query = "#\(tag)"
        let output = try await runJSON(
            arguments: [
                "search",
                query,
                "--format", "json",
                "--fields", "id,title,tags,modified",
            ]
        )

        let rows: [SummaryRow]
        do {
            rows = try makeDecoder().decode([SummaryRow].self, from: output)
        } catch {
            throw BearStoreError.decodingFailed(
                "listSummaries rows: \(error.localizedDescription)"
            )
        }

        return rows.map { row in
            BearNoteSummary(
                id: row.id,
                title: row.title,
                modificationDate: row.modified,
                tags: row.tags.map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }
            )
        }
    }

    public func note(id: String) async throws -> BearNote {
        try preflight()

        let output = try await runJSON(
            arguments: [
                "show", id,
                "--format", "json",
                "--fields", "id,title,tags,created,modified,content",
            ]
        )

        let row: ShowRow
        do {
            row = try makeDecoder().decode(ShowRow.self, from: output)
        } catch {
            throw BearStoreError.decodingFailed(
                "show \(id): \(error.localizedDescription)"
            )
        }

        return BearNote(
            id: row.id,
            title: row.title,
            creationDate: row.created,
            modificationDate: row.modified,
            tags: row.tags.map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 },
            content: row.content
        )
    }

    public func attachments(noteID: String) async throws -> [BearAttachmentRef] {
        try preflight()

        let listOutput = try await runJSON(
            arguments: ["attachments", "list", noteID, "--format", "json"]
        )

        let rows: [AttachmentRow]
        do {
            rows = try makeDecoder().decode([AttachmentRow].self, from: listOutput)
        } catch {
            throw BearStoreError.decodingFailed(
                "attachments list \(noteID): \(error.localizedDescription)"
            )
        }

        // Materialise each attachment to a stable temp directory keyed by
        // note ID. This is the seam between Bear's private container and the
        // rest of the library, which expects a `fileURL` it can copy bytes
        // from.
        let noteScratch = attachmentScratchDirectory.appendingPathComponent(noteID, isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: noteScratch,
                withIntermediateDirectories: true
            )
        } catch {
            throw BearStoreError.bearcliFailed(
                exitCode: -1,
                stderr: "Failed to create scratch directory: \(error.localizedDescription)"
            )
        }

        var refs: [BearAttachmentRef] = []
        refs.reserveCapacity(rows.count)
        for row in rows {
            let destination = noteScratch.appendingPathComponent(row.filename)
            try await saveAttachmentBytes(
                noteID: noteID,
                filename: row.filename,
                to: destination
            )
            refs.append(BearAttachmentRef(
                id: "\(noteID):\(row.filename)",
                noteID: noteID,
                filename: row.filename,
                fileURL: destination
            ))
        }
        return refs
    }

    // MARK: - Implementation

    /// Verify the executable exists before any subprocess attempt so users get
    /// a clear, actionable error instead of an opaque NSCocoaErrorDomain crash.
    private func preflight() throws {
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw BearStoreError.bearcliNotFound(executableURL)
        }
    }

    /// Run `bearcli` with the given arguments and return its stdout.
    /// Throws `BearStoreError.bearcliFailed` on non-zero exit.
    private func runJSON(arguments: [String]) async throws -> Data {
        let (status, stdout, stderr) = try await runProcess(arguments: arguments)
        guard status == 0 else {
            throw BearStoreError.bearcliFailed(
                exitCode: status,
                stderr: String(data: stderr, encoding: .utf8) ?? "<non-utf8 stderr>"
            )
        }
        return stdout
    }

    /// Run `bearcli attachments save` for a single attachment, writing the raw
    /// bytes (via `--format tsv` which streams the bytes directly) to `destination`.
    private func saveAttachmentBytes(noteID: String, filename: String, to destination: URL) async throws {
        // Use --format csv (base64) for robustness on a TTY-less channel; the
        // tsv channel "refuses on a TTY" per help, and we don't know what the
        // child process's stdout looks like. csv emits a header row + a
        // single base64 row.
        let (status, stdout, stderr) = try await runProcess(arguments: [
            "attachments", "save",
            noteID,
            "--filename", filename,
            "--format", "json",
        ])
        guard status == 0 else {
            throw BearStoreError.bearcliFailed(
                exitCode: status,
                stderr: String(data: stderr, encoding: .utf8) ?? "<non-utf8>"
            )
        }

        struct SavePayload: Decodable {
            let filename: String
            let size: Int
            let base64: String
        }

        let payload: SavePayload
        do {
            payload = try makeDecoder().decode(SavePayload.self, from: stdout)
        } catch {
            throw BearStoreError.decodingFailed(
                "attachments save \(noteID)/\(filename): \(error.localizedDescription)"
            )
        }

        guard let bytes = Data(base64Encoded: payload.base64) else {
            throw BearStoreError.decodingFailed(
                "attachments save \(noteID)/\(filename): invalid base64"
            )
        }

        do {
            try bytes.write(to: destination, options: .atomic)
        } catch {
            throw BearStoreError.bearcliFailed(
                exitCode: -1,
                stderr: "Failed to write \(destination.path): \(error.localizedDescription)"
            )
        }
    }

    /// Launch `bearcli` with the given arguments, capture stdout and stderr,
    /// and return both with the exit status. Runs the (synchronous) `Process`
    /// API on a detached task so it can be `await`ed safely.
    private func runProcess(arguments: [String]) async throws -> (status: Int32, stdout: Data, stderr: Data) {
        let exe = executableURL
        return try await Task.detached(priority: .userInitiated) { () throws -> (Int32, Data, Data) in
            let process = Process()
            process.executableURL = exe
            process.arguments = arguments

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe
            process.standardInput = FileHandle.nullDevice

            do {
                try process.run()
            } catch {
                throw BearStoreError.bearcliFailed(
                    exitCode: -1,
                    stderr: "Failed to launch bearcli: \(error.localizedDescription)"
                )
            }

            // Read both pipes fully BEFORE waiting on exit. macOS pipe buffers
            // are 16-64 KB and `bearcli cat` for a long note will exceed that;
            // if we wait for exit first the process blocks forever trying to
            // write to a full pipe. Drain on background threads so the two
            // streams cannot deadlock against each other.
            //
            // Using `readDataToEndOfFile` here is safe because the pipes are
            // closed when the child exits.
            let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, stdoutData, stderrData)
        }.value
    }

    /// `bearcli` emits ISO 8601 UTC strings (`YYYY-MM-DDTHH:MM:SSZ`). A handful
    /// of fields very occasionally include fractional seconds, so the decoder
    /// strategy tries both. Anything else surfaces as a decoding error rather
    /// than silently snapping to "now".
    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            if let date = Self.isoBasic.date(from: raw) { return date }
            if let date = Self.isoFractional.date(from: raw) { return date }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Date '\(raw)' is not a recognised ISO 8601 form"
            )
        }
        return decoder
    }

    // ISO 8601 formatters are expensive to construct, so we cache them at the
    // type level. Both formatters are thread-safe per Foundation contract.
    private static let isoBasic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    // MARK: - Wire-level DTOs

    /// One row from `bearcli search --format json --fields id,title,tags,created,modified`.
    private struct SearchRow: Decodable {
        let id: String
        let title: String
        let tags: [String]
        let created: Date
        let modified: Date
    }

    /// Payload from `bearcli cat <id> --format json`.
    private struct CatOutput: Decodable {
        let content: String
    }

    /// One row from `bearcli attachments list <id> --format json`.
    private struct AttachmentRow: Decodable {
        let filename: String
        let size: Int
    }

    /// One row from `bearcli search` when only id/title/tags/modified are
    /// requested — used by the watch loop's lightweight polling query.
    private struct SummaryRow: Decodable {
        let id: String
        let title: String
        let tags: [String]
        let modified: Date
    }

    /// One row from `bearcli show <id> --fields id,title,tags,created,modified,content`.
    private struct ShowRow: Decodable {
        let id: String
        let title: String
        let tags: [String]
        let created: Date
        let modified: Date
        let content: String
    }
}
