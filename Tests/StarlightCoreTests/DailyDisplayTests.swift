import Foundation
import XCTest
@testable import StarlightCore

final class DailyDisplayTests: XCTestCase {
    func testRequestedEnglishDateFormatForDailyNote() {
        let note = Note(id: "Daily/2026-09-27.md", title: "2026-09-27", isDaily: true, modifiedAt: .distantPast)
        XCTAssertEqual(note.displayTitle, "Sun Sep 27, 2026")
        XCTAssertEqual(note.id, "Daily/2026-09-27.md", "Display format must not rename files or break links")
    }
    func testSingleDigitDayHasNoLeadingZero() {
        let note = Note(id: "Daily/2026-09-06.md", title: "2026-09-06", isDaily: true, modifiedAt: .distantPast)
        XCTAssertEqual(note.displayTitle, "Sun Sep 6, 2026")
    }
    func testNamedNoteTitleIsUnchanged() {
        let note = Note(id: "Ideas.md", title: "Ideas", isDaily: false, modifiedAt: .distantPast)
        XCTAssertEqual(note.displayTitle, "Ideas")
    }
}
