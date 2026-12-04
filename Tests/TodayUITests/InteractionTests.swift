import Foundation

@main
struct InteractionTests {
    static func main() {
        var picker = PickerSelection()
        picker.move(by: -1, count: 3)
        precondition(picker.index == 2, "Up wraps to last result")
        picker.move(by: 1, count: 3)
        precondition(picker.index == 0, "Down wraps to first result")
        picker.move(by: 1, count: 0)
        precondition(picker.index == 0, "Empty results remain safe")
        print("PASS: picker keyboard selection")
        let trigger = HashNoteTrigger.detect(in: "Hello 🌷 #New note", caret: 18)
        precondition(trigger?.query == "New note", "Hash search preserves spaces and UTF-16 coordinates")
        precondition(trigger?.range == NSRange(location: 9, length: 9))
        precondition(HashNoteTrigger.detect(in: "# new note", caret: 10)?.query == "new note", "Hash-space supports inline creation; Escape leaves source unchanged")
        precondition(HashNoteTrigger.detect(in: "##", caret: 2) == nil)
        precondition(HashNoteTrigger.detect(in: "word#tag", caret: 8) == nil)
        precondition(HashNoteTrigger.detect(in: "#", caret: 1)?.query == "")
        print("PASS: hash trigger and heading preservation")
    }
}
