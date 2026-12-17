import Foundation

/// Lists and runs the user's shortcuts through Apple's `shortcuts` command-line
/// tool, which ships with macOS 12 and later.
///
/// Going through the tool is what keeps Shortcuts tiles permission-free: it talks
/// to the Shortcuts service directly, where the AppleScript route ("Shortcuts
/// Events") would first ask the user to allow Automation. A prompt that a
/// shortcut's own actions need comes from Shortcuts, not from Jetty Prime.
///
/// The parsing is pure; the process plumbing is plain Foundation, so both build
/// and test on Linux too (where the tool itself doesn't exist).
enum ShortcutsCLI {

    /// One shortcut as `shortcuts list --show-identifiers` reports it.
    struct Shortcut: Equatable {
        var name: String
        /// Stable across renames. Nil when the listing carried no identifier.
        var identifier: String?
    }

    /// Why listing or running a shortcut failed.
    enum Failure: Error, Equatable {
        /// The tool couldn't be started, for example because it is missing.
        case couldNotStart(String)
        /// The tool ran and exited non-zero. `message` is what it printed to
        /// standard error when that stream was captured, else empty.
        case failed(status: Int32, message: String)

        /// A sentence to show the user.
        var message: String {
            switch self {
            case .couldNotStart(let detail):
                return "The Shortcuts command-line tool couldn't start. \(detail)"
            case .failed(let status, let message):
                let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? "The shortcut stopped with an error (status \(status))." : trimmed
            }
        }
    }

    static let toolURL = URL(fileURLWithPath: "/usr/bin/shortcuts")

    // MARK: Parsing

    /// Parses `shortcuts list --show-identifiers`: one shortcut per line, written
    /// `Name (IDENTIFIER)`. A name can contain parentheses itself, so only a
    /// trailing group that is a UUID counts as the identifier, and a line without
    /// one is all name. Blank lines are skipped, and a repeat of an identifier (or,
    /// without one, of a name) keeps the first.
    static func parseList(_ output: String) -> [Shortcut] {
        var seen = Set<String>()
        var shortcuts: [Shortcut] = []
        for line in output.split(whereSeparator: \.isNewline) {
            guard !line.allSatisfy(\.isWhitespace) else { continue }
            let shortcut = parseLine(String(line))
            guard seen.insert(shortcut.identifier ?? shortcut.name).inserted else { continue }
            shortcuts.append(shortcut)
        }
        return shortcuts
    }

    private static func parseLine(_ line: String) -> Shortcut {
        guard line.hasSuffix(")"), let open = line.range(of: " (", options: .backwards) else {
            return Shortcut(name: line, identifier: nil)
        }
        let name = String(line[..<open.lowerBound])
        let candidate = String(line[open.upperBound..<line.index(before: line.endIndex)])
        guard !name.isEmpty, UUID(uuidString: candidate) != nil else {
            return Shortcut(name: line, identifier: nil)
        }
        return Shortcut(name: name, identifier: candidate)
    }

    /// The tool arguments that run a shortcut: by identifier when there is one, so
    /// a renamed shortcut still runs, else by name. Nil when there is neither.
    static func runArguments(name: String?, identifier: String?) -> [String]? {
        if let identifier, !identifier.isEmpty { return ["run", identifier] }
        guard let name, !name.isEmpty else { return nil }
        // `--` ends the options, so a name like "--help" runs instead of printing help.
        // Only then: a plain name keeps the exact form the tool documents.
        return name.hasPrefix("-") ? ["run", "--", name] : ["run", name]
    }

    /// The URL that opens a shortcut in the Shortcuts app. Its URL scheme finds a
    /// shortcut by name only, so a shortcut renamed since it was added opens the list.
    static func editURL(name: String?) -> URL? {
        var components = URLComponents()
        components.scheme = "shortcuts"
        components.host = "open-shortcut"
        if let name {
            // `URLQueryItem` leaves `+` (and the separators around it) unescaped, and a
            // query decoder may read a bare `+` as a space.
            var allowed = CharacterSet.urlQueryAllowed
            allowed.remove(charactersIn: "+&=")
            guard let value = name.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
            components.percentEncodedQuery = "name=" + value
        }
        return components.url
    }

    // MARK: Running the tool

    /// Lists the user's shortcuts. Waits for the tool, so call it off the main thread.
    static func list(toolURL: URL = toolURL) -> Result<[Shortcut], Failure> {
        let result = execute(toolURL: toolURL, arguments: ["list", "--show-identifiers"],
                             capturing: .standardOutput)
        switch result {
        case .failure(let failure):
            return .failure(failure)
        case .success(let finished) where finished.status != 0:
            return .failure(.failed(status: finished.status, message: ""))
        case .success(let finished):
            return .success(parseList(finished.text))
        }
    }

    /// Starts the tool with `arguments` and returns at once. `completion` runs on
    /// the main queue when the tool exits: nil if it succeeded, else why not.
    static func run(arguments: [String], toolURL: URL = toolURL,
                    completion: @escaping (Failure?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let failure = runAndWait(arguments: arguments, toolURL: toolURL)
            DispatchQueue.main.async { completion(failure) }
        }
    }

    /// `run`'s synchronous core, separate so tests can drive it without a run loop.
    static func runAndWait(arguments: [String], toolURL: URL = toolURL) -> Failure? {
        switch execute(toolURL: toolURL, arguments: arguments, capturing: .standardError) {
        case .failure(let failure):
            return failure
        case .success(let finished):
            return finished.status == 0 ? nil : .failed(status: finished.status, message: finished.text)
        }
    }

    private enum CapturedStream { case standardOutput, standardError }

    private struct Finished {
        var status: Int32
        var text: String
    }

    /// Starts the tool, reads one stream to its end, then waits for the exit.
    ///
    /// Only one stream is ever piped; the other goes to /dev/null. A child that
    /// fills a pipe's buffer blocks until someone reads it, so with two pipes,
    /// reading one to the end could wait forever on a child stuck writing the other.
    private static func execute(toolURL: URL, arguments: [String],
                                capturing stream: CapturedStream) -> Result<Finished, Failure> {
        let process = Process()
        process.executableURL = toolURL
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        switch stream {
        case .standardOutput:
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
        case .standardError:
            process.standardOutput = FileHandle.nullDevice
            process.standardError = pipe
        }

        do {
            try process.run()
        } catch {
            return .failure(.couldNotStart(error.localizedDescription))
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return .success(Finished(status: process.terminationStatus,
                                 text: String(decoding: data, as: UTF8.self)))
    }
}
