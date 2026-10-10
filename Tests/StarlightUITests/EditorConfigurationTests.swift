import AppKit
import MarkdownEngine

@main
struct EditorConfigurationTests {
    @MainActor static func main() {
        let configuration = StarlightAppearance.editor
        precondition(configuration.services.wikiLinks.resolve(displayName: "A new note", range: NSRange(location: 0, length: 10))?.exists == true,
                     "A wiki link must be clickable even before its local note is created")
        precondition(configuration.services.wikiLinks.resolve(displayName: " ", range: NSRange(location: 0, length: 1)) == nil)
        let request = EmbeddedImageRequest(name: "https://example.com/image.png")
        precondition(configuration.services.images.image(for: request) == nil, "Remote images never load")
        print("PASS: wiki create-on-click configuration; remote images disabled")
    }
}
