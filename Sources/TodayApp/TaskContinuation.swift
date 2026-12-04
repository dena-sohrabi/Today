import Foundation

struct TaskContinuation {
    let range: NSRange
    let text: String

    static func detect(in text: String, editedRange: NSRange, replacement: String) -> Self? {
        let source = text as NSString
        guard replacement == "\n", editedRange.length == 0,
              editedRange.location > 0, editedRange.location < source.length,
              source.substring(with: NSRange(location: editedRange.location, length: 1)) == "\n" else { return nil }
        let before = source.substring(to: editedRange.location) as NSString
        let lineStart = before.range(of: "\n", options: .backwards).location
        let start = lineStart == NSNotFound ? 0 : lineStart + 1
        let line = before.substring(from: start)
        guard !TimeInsertion.isCode(before: before.substring(to: start)),
              let regex = try? NSRegularExpression(pattern: #"^([ \t]*)([-+*])[ \t]+\[[ xX]\][ \t]*(.*)$"#),
              let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) else { return nil }
        let value = line as NSString
        let indentation = value.substring(with: match.range(at: 1))
        let bullet = value.substring(with: match.range(at: 2))
        let content = value.substring(with: match.range(at: 3))
        if content.trimmingCharacters(in: .whitespaces).isEmpty {
            return Self(range: NSRange(location: start, length: editedRange.location - start + 1), text: "\n")
        }
        return Self(range: NSRange(location: editedRange.location, length: 1), text: "\n\(indentation)\(bullet) [ ] ")
    }
}
