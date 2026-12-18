import XCTest
@testable import Jetty

/// `ShortcutsCLI`: the listing parser, the run arguments, and the process plumbing.
/// The plumbing tests stand `/bin/sh` in for the `shortcuts` tool, which exists only
/// on macOS, so they run on Linux as well.
final class ShortcutsCLITests: XCTestCase {

    // MARK: Parsing

    func testParsesNamesAndIdentifiers() {
        let output = """
        Morning Routine (0E1E2E3E-1111-4222-8333-944445555666)
        Resize Images (a1b2c3d4-e5f6-4a5b-8c7d-0123456789ab)

        """
        XCTAssertEqual(ShortcutsCLI.parseList(output), [
            .init(name: "Morning Routine", identifier: "0E1E2E3E-1111-4222-8333-944445555666"),
            .init(name: "Resize Images", identifier: "a1b2c3d4-e5f6-4a5b-8c7d-0123456789ab"),
        ])
    }

    func testParenthesesInANameAreNotAnIdentifier() {
        // Only a trailing UUID counts; "(Work)" stays part of the name.
        let output = """
        Timer (Work) (0E1E2E3E-1111-4222-8333-944445555666)
        Log Hours (Work)
        """
        XCTAssertEqual(ShortcutsCLI.parseList(output), [
            .init(name: "Timer (Work)", identifier: "0E1E2E3E-1111-4222-8333-944445555666"),
            .init(name: "Log Hours (Work)", identifier: nil),
        ])
    }

    func testSkipsBlankLinesAndRepeatsAndKeepsSpacesInNames() {
        let output = "Backup\r\n\r\n   \nBackup\n Leading Space\n"
        XCTAssertEqual(ShortcutsCLI.parseList(output), [
            .init(name: "Backup", identifier: nil),
            .init(name: " Leading Space", identifier: nil),
        ])
    }

    func testRunArgumentsPreferTheIdentifier() {
        XCTAssertEqual(ShortcutsCLI.runArguments(name: "Backup", identifier: "ABC"), ["run", "ABC"])
        XCTAssertEqual(ShortcutsCLI.runArguments(name: "Backup", identifier: nil), ["run", "Backup"])
        XCTAssertEqual(ShortcutsCLI.runArguments(name: "Backup", identifier: ""), ["run", "Backup"])
        XCTAssertNil(ShortcutsCLI.runArguments(name: "", identifier: nil))
        XCTAssertNil(ShortcutsCLI.runArguments(name: nil, identifier: nil))
    }

    // MARK: Process plumbing

    private let shell = URL(fileURLWithPath: "/bin/sh")

    func testSuccessfulRunReportsNoFailure() {
        XCTAssertNil(ShortcutsCLI.runAndWait(arguments: ["-c", "exit 0"], toolURL: shell))
    }

    func testFailedRunReportsTheStatusAndWhatTheToolPrinted() {
        let failure = ShortcutsCLI.runAndWait(arguments: ["-c", "echo 'No shortcut named Backup' >&2; exit 3"],
                                              toolURL: shell)
        XCTAssertEqual(failure, .failed(status: 3, message: "No shortcut named Backup\n"))
        XCTAssertEqual(failure?.message, "No shortcut named Backup")
    }

    func testSilentFailureStillGetsAMessage() {
        let failure = ShortcutsCLI.runAndWait(arguments: ["-c", "exit 1"], toolURL: shell)
        XCTAssertEqual(failure, .failed(status: 1, message: ""))
        XCTAssertEqual(failure?.message, "The shortcut stopped with an error (status 1).")
    }

    func testMissingToolCannotStart() {
        let missing = URL(fileURLWithPath: "/nonexistent/shortcuts")
        guard case .couldNotStart = ShortcutsCLI.runAndWait(arguments: ["run", "Backup"], toolURL: missing) else {
            return XCTFail("a missing tool must report couldNotStart")
        }
        guard case .failure(.couldNotStart) = ShortcutsCLI.list(toolURL: missing) else {
            return XCTFail("listing with a missing tool must report couldNotStart")
        }
    }

    func testListingFailsWhenTheToolExitsNonZero() {
        // `sh list --show-identifiers` looks for a script called "list" and fails.
        guard case .failure(.failed(let status, _)) = ShortcutsCLI.list(toolURL: shell) else {
            return XCTFail("a non-zero exit must not parse as an empty list")
        }
        XCTAssertNotEqual(status, 0)
    }

    /// A name that starts with a dash would otherwise be read as an option (e.g.
    /// `--help` prints help and "succeeds").
    func testNamesThatLookLikeOptionsAreRunAsNames() {
        XCTAssertEqual(ShortcutsCLI.runArguments(name: "--help", identifier: nil), ["run", "--", "--help"])
        XCTAssertEqual(ShortcutsCLI.runArguments(name: "Backup", identifier: nil), ["run", "Backup"])
    }

    /// `+` stays literal: a query decoder may read a bare `+` as a space.
    func testEditURLEscapesTheName() throws {
        let url = try XCTUnwrap(ShortcutsCLI.editURL(name: "A+B & C"))
        XCTAssertEqual(url.absoluteString, "shortcuts://open-shortcut?name=A%2BB%20%26%20C")
        XCTAssertEqual(ShortcutsCLI.editURL(name: nil)?.absoluteString, "shortcuts://open-shortcut")
    }
}
