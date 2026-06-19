import ArgumentParser
import Kodiak
import Foundation

/// `kodiak clean` — remove the configured `output_directory` so the next
/// build starts from a clean slate. Useful for clearing orphan files left by
/// renamed posts or notes that lost the source tag.
///
/// Doesn't touch anything outside `output_directory`. If the directory
/// doesn't exist, the command is a no-op (exit 0).
struct CleanCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "clean",
        abstract: "Remove the output directory."
    )

    @Option(name: .customLong("config"), help: "Path to a TOML file. When omitted, configuration is loaded from the Bear note tagged with --config-tag.")
    var configPath: String?

    @Option(name: .customLong("config-tag"), help: "Bear sub-tag identifying the configuration note (default: \(Config.defaults.configTag)).")
    var configTagOverride: String?

    @Option(name: .customLong("output"), help: "Output directory (overrides config).")
    var outputOverride: String?

    @Flag(name: .customLong("verbose"), help: "Verbose progress logging.")
    var verbose: Bool = false

    func run() async throws {
        do {
            try await runClean()
        } catch {
            writeStandardError(formattedError(error))
            throw kodiakExitCode(for: error)
        }
    }

    private func runClean() async throws {
        let store = BearCLIStore()
        var config: Config
        if let configPath, !configPath.isEmpty {
            config = try Config.load(from: URL(fileURLWithPath: configPath))
        } else {
            let tag = configTagOverride ?? Config.defaults.configTag
            config = try await Config.loadFromBear(store: store, tag: tag)
        }
        if let outputOverride {
            config.outputDirectory = URL(fileURLWithPath: outputOverride)
        }

        let target = config.outputDirectory
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        let exists = fm.fileExists(atPath: target.path, isDirectory: &isDirectory)
        if !exists {
            if verbose {
                print("No output directory at \(target.path); nothing to clean.")
            }
            return
        }
        guard isDirectory.boolValue else {
            // Refuse to delete a regular file the user has pointed `output`
            // at — almost certainly a misconfiguration.
            throw CleanError.notADirectory(target)
        }

        do {
            try fm.removeItem(at: target)
        } catch {
            throw CleanError.removalFailed(target, underlying: error.localizedDescription)
        }
        if verbose {
            print("Removed \(target.path).")
        }
    }
}

enum CleanError: Error, CustomStringConvertible {
    case notADirectory(URL)
    case removalFailed(URL, underlying: String)

    var description: String {
        switch self {
        case .notADirectory(let url):
            return "Refusing to clean: \(url.path) exists but is not a directory."
        case .removalFailed(let url, let underlying):
            return "Failed to remove \(url.path): \(underlying)"
        }
    }
}
