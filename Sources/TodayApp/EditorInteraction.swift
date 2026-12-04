import Foundation

struct PickerSelection {
    var index = 0

    mutating func move(by delta: Int, count: Int) {
        guard count > 0 else { index = 0; return }
        index = ((index + delta) % count + count) % count
    }
}

struct HashNoteTrigger: Equatable {
    let range: NSRange
    let query: String

    static func detect(in text: String, caret: Int) -> Self? {
        let source = text as NSString
        guard caret > 0, caret <= source.length else { return nil }
        let prefix = source.substring(to: caret) as NSString
        let hash = prefix.range(of: "#", options: .backwards)
        guard hash.location != NSNotFound else { return nil }
        if hash.location > 0 {
            let previous = prefix.substring(with: NSRange(location: hash.location - 1, length: 1))
            guard previous == " " || previous == "\n" || previous == "\t" else { return nil }
        }
        let query = prefix.substring(from: hash.location + 1)
        guard !query.contains("\n"), !query.contains("#"), !query.contains("["), !query.contains("]") else { return nil }
        // A hash inside inline/fenced code is ordinary source, not navigation.
        let before = prefix.substring(to: hash.location)
        guard before.filter({ $0 == "`" }).count % 2 == 0 else { return nil }
        return Self(range: NSRange(location: hash.location, length: caret - hash.location), query: query.trimmingCharacters(in: .whitespaces))
    }
}
