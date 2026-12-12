import Foundation

public enum ConfigFile {
    /// `~/.config/cue/config.json`.
    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".config/cue/config.json", directoryHint: .notDirectory)
    }

    /// Written when the config file does not exist yet.
    public static let initialContents = "{\n  \"rules\": []\n}\n"

    /// Creates the config with no rules when nothing exists at `url`; an existing file is left untouched.
    @discardableResult
    public static func createIfMissing(at url: URL) throws(ConfigError) -> Bool {
        let manager = FileManager.default
        guard !manager.fileExists(atPath: url.path(percentEncoded: false)) else { return false }
        do {
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(initialContents.utf8).write(to: url, options: .withoutOverwriting)
            return true
        } catch {
            throw ConfigError("cannot create \(url.path(percentEncoded: false)): \(error.localizedDescription)")
        }
    }

    public enum SaveConflict: Error {
        case changedOnDisk
    }

    /// Reread inside the coordinated write so a pending watcher notification cannot hide an external edit.
    public static func save(_ candidate: Config, replacing original: Config, at url: URL) throws {
        let data = try candidate.encoded()
        guard try Config.parse(data) == candidate else {
            throw ConfigError("The draft cannot be represented in the config file.")
        }
        // Atomic replacement should update a linked config's contents, preserving the link itself.
        let destination = url.resolvingSymlinksInPath()
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: destination, options: [], error: &coordinationError) { file in
            result = Result {
                guard try read(from: file).get() == original else {
                    throw SaveConflict.changedOnDisk
                }
                try data.write(to: file, options: .atomic)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw ConfigError("The config write did not complete.") }
        try result.get()
    }

    /// Reads and validates the config at `url`, first creating it with no rules when it does not exist.
    public static func load(from url: URL) -> Result<Config, ConfigError> {
        loadForLaunch(from: url).result
    }

    /// Only the process that wrote the initial file can offer first-run setup.
    package static func loadForLaunch(from url: URL) -> (result: Result<Config, ConfigError>, created: Bool) {
        do {
            let created = try createIfMissing(at: url)
            return (read(from: url), created)
        } catch {
            return (.failure(error), false)
        }
    }

    /// Reads and validates the config at `url`. A missing file is an error: when it was deleted while Cue runs, the
    /// rules in force stay until it is back.
    public static func read(from url: URL) -> Result<Config, ConfigError> {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return .failure(ConfigError("cannot read \(url.path(percentEncoded: false)): \(error.localizedDescription)"))
        }
        return Result { () throws(ConfigError) in try Config.parse(data) }
    }
}

/// The rules in force and the latest config problem. A failed load keeps the last working rules.
public struct ConfigState: Equatable, Sendable {
    public private(set) var rules: [Rule] = []
    public private(set) var error: ConfigError?

    public init() {}

    public mutating func apply(_ result: Result<Config, ConfigError>) {
        switch result {
        case .success(let config):
            rules = config.rules
            error = nil
        case .failure(let failure):
            error = failure
        }
    }
}
