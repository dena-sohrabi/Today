import Foundation

@main struct DateFormatCheck {
    static func main() {
        let note = Note(id: "Daily/2026-09-27.md", title: "2026-09-27", isDaily: true, modifiedAt: .distantPast)
        precondition(note.displayTitle == "Sun Sep 27, 2026", "Daily labels use requested English format")
        print("PASS: Sun Sep 27, 2026")
    }
}
