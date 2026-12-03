import Foundation
import Darwin
import XCTest
@testable import StarlightCore

final class NoteStoreTests: XCTestCase {
    var directory: URL!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("starlight-tests-\(UUID().uuidString)")
    }
    override func tearDownWithError() throws { if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) } }

    func testCreationPreservesSymlinkCollisions() throws {
        let store = try NoteStore(directory: directory)
        let target = directory.appendingPathComponent("target.txt")
        try "Keep this".write(to: target, atomically: true, encoding: .utf8)
        for (title, destination) in [("Existing", target), ("Dangling", directory.appendingPathComponent("missing.txt"))] {
            let link = directory.appendingPathComponent(title + ".md")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: destination)
            XCTAssertThrowsError(try store.create(title: title))
            XCTAssertEqual(try? FileManager.default.destinationOfSymbolicLink(atPath: link.path), destination.path)
        }
        let daily = try store.daily()
        let dailyURL = directory.appendingPathComponent(daily.id)
        try FileManager.default.removeItem(at: dailyURL)
        try FileManager.default.createSymbolicLink(at: dailyURL, withDestinationURL: target)
        XCTAssertThrowsError(try store.daily())
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: dailyURL.path), target.path)
        XCTAssertEqual(try String(contentsOf: target), "Keep this")
    }

    func testIndexIncludesOnlyRegularMarkdownFiles() throws {
        let store = try NoteStore(directory: directory)
        try "متن فارسی 🌸".write(to: directory.appendingPathComponent("یادداشت.MD"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("folder.md"), withIntermediateDirectories: true)
        try "private".write(to: directory.appendingPathComponent("secret.txt"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("linked.md"), withDestinationURL: directory.appendingPathComponent("secret.txt"))
        let notes = try store.list()
        XCTAssertEqual(notes.map(\.title), ["یادداشت"])
        if let note = notes.first { XCTAssertEqual(try store.read(note), "متن فارسی 🌸") }
    }

    func testSeparateNoteSessionsDoNotRefreshEachOthersBaseline() throws {
        let store = try NoteStore(directory: directory)
        let first = try store.create(title: "Shared")
        try store.save("Original", for: first)
        let second = try XCTUnwrap(store.resolve(title: "Shared"))
        XCTAssertEqual(try store.read(second), "Original")
        try store.save("Second editor", for: second)
        XCTAssertThrowsError(try store.save("Stale first editor", for: first))
        XCTAssertEqual(try store.read(first), "Second editor")
        // Explicitly reopening this instance intentionally accepts its new baseline.
        try store.save("Reopened first editor", for: first)
        try store.save("Another autosave", for: first)
        XCTAssertThrowsError(try store.save("Stale second editor", for: second))
        XCTAssertEqual(try store.read(first), "Another autosave")
    }

    func testSaveWaitsForOtherProcessAndValidatesAfterLock() throws {
        let store = try NoteStore(directory: directory)
        let note = try store.create(title: "Shared")
        try store.save("Original", for: note)
        let lock = open(directory.appendingPathComponent(".starlight.lock").path, O_RDWR | O_CREAT, 0o600)
        XCTAssertGreaterThanOrEqual(lock, 0)
        guard lock >= 0 else { return }
        defer { flock(lock, LOCK_UN); close(lock) }
        XCTAssertEqual(flock(lock, LOCK_EX), 0)

        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        child.arguments = ["xctest", "-XCTest", "StarlightCoreTests.NoteStoreTests/testCooperatingWriterChild", Bundle(for: Self.self).bundleURL.path]
        child.environment = ProcessInfo.processInfo.environment.merging(["STARLIGHT_WRITER_TEST_DIRECTORY": directory.path]) { _, new in new }
        let log = directory.appendingPathComponent("child.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let output = try FileHandle(forWritingTo: log)
        defer { try? output.close() }
        child.standardOutput = output
        child.standardError = output
        try child.run()
        defer { if child.isRunning { child.terminate(); child.waitUntilExit() } }
        let ready = directory.appendingPathComponent("ready")
        let result = directory.appendingPathComponent("result")
        let deadline = Date().addingTimeInterval(10)
        while !FileManager.default.fileExists(atPath: ready.path), child.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: ready.path), (try? String(contentsOf: log)) ?? "No child log")
        Thread.sleep(forTimeInterval: 0.15)
        XCTAssertFalse(FileManager.default.fileExists(atPath: result.path), "Writer must not save while another process holds the lock")
        try "Other writer won".write(to: directory.appendingPathComponent(note.id), atomically: true, encoding: .utf8)
        XCTAssertEqual(flock(lock, LOCK_UN), 0)
        while child.isRunning, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertFalse(child.isRunning, "Child writer timed out")
        if !child.isRunning { XCTAssertEqual(child.terminationStatus, 0, (try? String(contentsOf: log)) ?? "No child log") }
        XCTAssertEqual(try String(contentsOf: result), "conflict")
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent(note.id)), "Other writer won")
    }

    func testCooperatingWriterChild() throws {
        guard let path = ProcessInfo.processInfo.environment["STARLIGHT_WRITER_TEST_DIRECTORY"] else {
            throw XCTSkip("Only run as a subprocess of the lock regression test")
        }
        let root = URL(fileURLWithPath: path)
        let store = try NoteStore(directory: root)
        let note = try XCTUnwrap(store.resolve(title: "Shared"))
        XCTAssertEqual(try store.read(note), "Original")
        try Data().write(to: root.appendingPathComponent("ready"))
        let result: String
        do {
            try store.save("Stale child", for: note)
            result = "saved"
        } catch NoteStoreError.externalChange {
            result = "conflict"
        }
        try result.write(to: root.appendingPathComponent("result"), atomically: true, encoding: .utf8)
    }

    func testSaveAlwaysRequiresCapturedBaseline() throws {
        let store = try NoteStore(directory: directory)
        let first = try store.create(title: "New")
        let existingURL = directory.appendingPathComponent("Existing.md")
        try "Existing content".write(to: existingURL, atomically: true, encoding: .utf8)
        let existing = try store.create(title: "Existing")
        let daily = try store.daily()
        for note in [first, existing, daily] {
            let url = directory.appendingPathComponent(note.id)
            try "External edit".write(to: url, atomically: true, encoding: .utf8)
            XCTAssertThrowsError(try store.save("Stale edit", for: note))
            XCTAssertEqual(try String(contentsOf: url), "External edit")
        }
        let unread = try XCTUnwrap(store.list().first)
        XCTAssertThrowsError(try store.save("Never opened", for: unread))
    }

    func testExternalEditIsNotSilentlyOverwritten() throws {
        let store = try NoteStore(directory: directory)
        let note = try store.create(title: "Shared")
        try store.save("Original", for: note)
        _ = try store.read(note)
        try "Edited in another editor".write(to: directory.appendingPathComponent(note.id), atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try store.save("Unsaved app text", for: note))
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent(note.id)), "Edited in another editor")
    }

    func testAgentTaskMergesWithTypingElsewhere() throws {
        let store = try NoteStore(directory: directory)
        let note = try store.create(title: "Daily")
        let url = directory.appendingPathComponent(note.id)
        try store.save("Diary line\n\n# todo\n- [ ] first\n", for: note)
        try "Diary line\n\n# todo\n- [ ] first\n- [ ] added by agent\n".write(to: url, atomically: true, encoding: .utf8)
        let saved = try store.save("Diary line, more\n\n# todo\n- [ ] first\n", for: note)
        let expected = "Diary line, more\n\n# todo\n- [ ] first\n- [ ] added by agent\n"
        XCTAssertEqual(saved, expected)
        XCTAssertEqual(try String(contentsOf: url), expected)
        XCTAssertEqual(try store.save(expected + "typed\n", for: note), expected + "typed\n", "Merge refreshes the baseline")
    }

    func testOverlappingEditsAreNotMerged() {
        XCTAssertNil(NoteStore.merge(base: "abc", ours: "abXc", theirs: "abYc"), "Same insertion point")
        XCTAssertNil(NoteStore.merge(base: "abcdef", ours: "aXXdef", theirs: "abcYef"), "Touching edits")
        XCTAssertEqual(NoteStore.merge(base: "abcdef", ours: "Xabcdef", theirs: "abcdefY"), "XabcdefY")
    }

    func testUnsafeOrEmptyTitlesCannotEscapeVault() throws {
        let store = try NoteStore(directory: directory)
        for title in ["", "  ", "../escaped", "a/b", ".secret", "[[name]]", "a|b", "line\nbreak"] {
            XCTAssertThrowsError(try store.create(title: title), "Accepted unsafe title: \(title)")
        }
        XCTAssertEqual(try store.list().count, 0)
    }

    func testDailyNotesUseLocalCalendarAndAreReused() throws {
        let store = try NoteStore(directory: directory)
        let day = Calendar.current.date(from: DateComponents(year: 2026, month: 9, day: 27, hour: 12))!
        let today = try store.daily(date: day)
        XCTAssertEqual(today.id, "Daily/2026-09-27.md")
        XCTAssertTrue(today.isDaily)
        try store.save("A little day", for: today)
        XCTAssertEqual(try store.daily(date: day).id, today.id)
        XCTAssertEqual(try store.read(today), "A little day")
        XCTAssertEqual(try store.list().count, 1)
        XCTAssertEqual(try store.resolve(title: "2026-09-27")?.id, today.id)
    }

    func testCreatingExistingTitleReusesNoteWithoutErasingIt() throws {
        let store = try NoteStore(directory: directory)
        let first = try store.create(title: "Starlight")
        try store.save("Do not lose this", for: first)
        let again = try store.create(title: "  starlight  ")
        XCTAssertEqual(first.id, again.id)
        XCTAssertEqual(try store.read(again), "Do not lose this")
        XCTAssertEqual(try store.list().count, 1)
    }

    func testCreatingNoteWritesMarkdownAndReopensIt() throws {
        let store = try NoteStore(directory: directory)
        let note = try store.create(title: "A quiet thought")
        try store.save("Hello **Starlight**\n", for: note)
        let reopened = try NoteStore(directory: directory)
        XCTAssertEqual(try reopened.list().map(\.title), ["A quiet thought"])
        XCTAssertEqual(try reopened.read(note), "Hello **Starlight**\n")
        XCTAssertTrue(note.id.hasSuffix(".md"))
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent(note.id), encoding: .utf8), "Hello **Starlight**\n")
    }

    func testRenameKeepsBodyAndRejectsCollisionsOrExternalChanges() throws {
        let store = try NoteStore(directory: directory)
        let untitled = try store.create(title: "Untitled")
        try store.save("A thought worth keeping", for: untitled)
        let other = try store.create(title: "Existing")
        XCTAssertThrowsError(try store.rename(untitled, to: other.title))
        XCTAssertEqual(try store.read(untitled), "A thought worth keeping")

        let renamed = try store.rename(untitled, to: "My thought")
        XCTAssertEqual(renamed.id, "My thought.md")
        XCTAssertEqual(try store.read(renamed), "A thought worth keeping")
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(untitled.id).path))
        try "Changed elsewhere".write(to: directory.appendingPathComponent(renamed.id), atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try store.rename(renamed, to: "Another title"))
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent(renamed.id)), "Changed elsewhere")
    }
}
