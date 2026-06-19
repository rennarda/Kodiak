import ArgumentParser
import Kodiak
import Foundation

/// The root command for the `kodiak` executable.
///
/// `ArgumentParser` dispatches to one of the subcommands (`build`, `list`)
/// based on the user's argv. The actual exit-code mapping lives on each
/// subcommand: the spec requires `ConfigError` to exit `2`, and every other
/// library error to exit `1`. `ArgumentParser` retains its own behaviour for
/// usage errors (exit `64`).
@main
struct KodiakCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "kodiak",
        abstract: "Build a static HTML blog from Bear notes.",
        subcommands: [BuildCommand.self, ListCommand.self, CleanCommand.self]
    )
}

// MARK: - Shared error helpers

/// Write a line to standard error. We deliberately go through `FileHandle`
/// rather than `FileHandle.standardError.write(...)` only because `print`'s
/// FileHandle convenience isn't available on every supported toolchain.
func writeStandardError(_ message: String) {
    let line = message.hasSuffix("\n") ? message : message + "\n"
    if let data = line.data(using: .utf8) {
        FileHandle.standardError.write(data)
    }
}

/// Map a thrown error to an `ExitCode` per the spec.
///
/// - `ConfigError`               → exit 2
/// - Everything else (PostIndexError, SiteBuilderError, PublishError,
///   BearStoreError, anything else) → exit 1
///
/// The message printed to stderr is always `"Error: <description>"`. For
/// types that conform to `CustomStringConvertible`, that yields the
/// human-readable form. For anything else, Swift's default string conversion
/// is a useful fallback.
func kodiakExitCode(for error: Error) -> ExitCode {
    switch error {
    case is ConfigError:
        return ExitCode(2)
    default:
        return ExitCode(1)
    }
}

/// Render an error to the form printed before exiting. Every library error
/// type conforms to `CustomStringConvertible` for a user-facing message; if
/// some future error type doesn't, the default Swift conversion is still a
/// reasonable fallback.
func formattedError(_ error: Error) -> String {
    "Error: \(error)"
}
