import Foundation

enum TimeInsertion {
    static func formattedTime(at date: Date = Date(), timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "h:mm a"
        formatter.amSymbol = "a.m."
        formatter.pmSymbol = "p.m."
        return formatter.string(from: date)
    }

    static func detect(in text: String, editedRange: NSRange, replacement: String) -> NSRange? {
        let source = text as NSString
        guard editedRange.length == 0, replacement == " " || replacement == "\n",
              editedRange.location >= 5, editedRange.location < source.length else { return nil }
        let range = NSRange(location: editedRange.location - 5, length: 6)
        guard source.substring(with: range) == "/time" + replacement else { return nil }
        let before = source.substring(to: range.location)
        guard before.isEmpty || before.last?.isWhitespace == true,
              !isCode(before: before) else { return nil }
        return range
    }

    // Conservative for unfinished code spans too: typing a slash command must
    // never alter source while the user is still composing its closing marker.
    static func isCode(before prefix: String) -> Bool {
        var fence: (marker: Character, count: Int)?
        var inlineTicks = 0
        let lines = prefix.components(separatedBy: "\n")
        for (index, line) in lines.enumerated() {
            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            if let marker = trimmed.first, marker == "`" || marker == "~" {
                let count = trimmed.prefix(while: { $0 == marker }).count
                if let open = fence {
                    if marker == open.marker, count >= open.count,
                       trimmed.dropFirst(count).allSatisfy({ $0.isWhitespace }) {
                        fence = nil
                    }
                    continue
                } else if count >= 3, inlineTicks == 0 {
                    fence = (marker, count)
                    continue
                }
            }
            guard fence == nil else { continue }
            if index == lines.count - 1, line.hasPrefix("    ") || line.hasPrefix("\t") { return true }
            var cursor = line.startIndex
            while cursor < line.endIndex {
                if line[cursor] == "\\", inlineTicks == 0 {
                    cursor = line.index(after: cursor)
                    if cursor < line.endIndex { cursor = line.index(after: cursor) }
                } else if line[cursor] == "`" {
                    let start = cursor
                    while cursor < line.endIndex, line[cursor] == "`" { cursor = line.index(after: cursor) }
                    let count = line.distance(from: start, to: cursor)
                    if inlineTicks == 0 { inlineTicks = count }
                    else if inlineTicks == count { inlineTicks = 0 }
                } else {
                    cursor = line.index(after: cursor)
                }
            }
        }
        return fence != nil || inlineTicks != 0
    }
}
