import Foundation

extension Note {
    /// Friendly English labels, independent of machine locale. Date-only file
    /// identifiers stay ISO so existing files and wiki links remain stable.
    public var displayTitle: String {
        guard isDaily else { return title }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.calendar = Calendar(identifier: .gregorian)
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "yyyy-MM-dd"
        parser.isLenient = false
        guard let date = parser.date(from: title) else { return title }
        parser.dateFormat = "EEE MMM d, yyyy"
        return parser.string(from: date)
    }
}
