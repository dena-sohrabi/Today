import Foundation

@main
struct TimeInsertionTests {
    static func main() {
        let result = TimeInsertion.detect(in: "At /time ", editedRange: NSRange(location: 8, length: 0), replacement: " ")
        precondition(result == NSRange(location: 3, length: 6), "Space must expand /time and retain its delimiter")
        for text in ["https://example.com/time ", "path/time ", "`/time ", "``/time ", "```swift\n/time ", "~~~\n/time ", "    /time ", "\t/time "] {
            precondition(TimeInsertion.detect(in: text, editedRange: NSRange(location: (text as NSString).length - 1, length: 0), replacement: " ") == nil, "Must not expand in URLs or code: \(text)")
        }
        for text in ["/time\n", "🌷 /time ", "```\ncode\n```\n/time ", "~~~\ncode\n~~~\n/time ", "`code` /time ", "``a ` b`` /time "] {
            let delimiter = String(text.suffix(1))
            let range = TimeInsertion.detect(in: text, editedRange: NSRange(location: (text as NSString).length - 1, length: 0), replacement: delimiter)
            precondition(range != nil, "Must expand outside code: \(text)")
            precondition((text as NSString).substring(with: range!) == "/time" + delimiter)
        }
        precondition(TimeInsertion.detect(in: "/time ", editedRange: NSRange(location: 0, length: 0), replacement: "/time ") == nil, "Bulk paste is not typing")
        precondition(TimeInsertion.detect(in: "/time ", editedRange: NSRange(location: 5, length: 1), replacement: " ") == nil, "Selection replacement is not typing")
        precondition(TimeInsertion.detect(in: "/time\t", editedRange: NSRange(location: 5, length: 0), replacement: "\t") == nil)
        precondition(TimeInsertion.detect(in: "/time ", editedRange: NSRange(location: NSNotFound, length: 0), replacement: " ") == nil)
        precondition(TimeInsertion.detect(in: "/timeX", editedRange: NSRange(location: 5, length: 0), replacement: " ") == nil, "Stale delimiter must not match")
        let utc = TimeZone(secondsFromGMT: 0)!
        let iso = ISO8601DateFormatter()
        for (instant, expected) in [("2026-09-28T00:05:00Z", "12:05 a.m."), ("2026-09-28T09:07:00Z", "9:07 a.m."), ("2026-09-28T12:00:00Z", "12:00 p.m."), ("2026-09-28T23:59:00Z", "11:59 p.m.")] {
            precondition(TimeInsertion.formattedTime(at: iso.date(from: instant)!, timeZone: utc) == expected, "Exact 12-hour format including midnight/noon")
        }
        precondition(TimeInsertion.formattedTime(at: iso.date(from: "2026-09-28T09:07:00Z")!, timeZone: TimeZone(secondsFromGMT: 12600)!) == "12:37 p.m.", "Use supplied local timezone")
        precondition(TimeInsertion.formattedTime(at: iso.date(from: "2026-09-28T09:07:00Z")!) == TimeInsertion.formattedTime(at: iso.date(from: "2026-09-28T09:07:00Z")!, timeZone: .current), "Default timezone is local")
        print("PASS: time insertion detection, delimiter preservation, code/URL/paste guards, UTF-16, local time formatting")
    }
}
