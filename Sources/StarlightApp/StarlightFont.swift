import AppKit
import CoreText
import MarkdownEngine
import SwiftUI

/// The app typeface: Paper Mono when its files ship with the app, otherwise
/// the system monospaced font. Fonts are registered for this process only.
@MainActor
enum StarlightFont {
    private static let family: String? = registerBundledFonts()
    /// Monospaced Latin fonts have no Persian or Arabic letters. The first of
    /// these installed on this Mac draws them instead of the system fallback.
    nonisolated static let persianFamily: String? = ["Dana", "IRANSansX", "IRANYekanX", "Vazirmatn"].first {
        NSFontDescriptor(fontAttributes: [.family: $0]).matchingFontDescriptor(withMandatoryKeys: [.family]) != nil
    }

    nonisolated static func addingPersianFallback(to font: NSFont, bold: Bool = false) -> NSFont {
        guard let persianFamily else { return font }
        var fallback = NSFontDescriptor(fontAttributes: [.family: persianFamily])
        if bold { fallback = fallback.withSymbolicTraits(.bold) }
        return NSFont(descriptor: font.fontDescriptor.addingAttributes([.cascadeList: [fallback]]), size: font.pointSize) ?? font
    }

    /// The Markdown engine builds its fonts by name; give those the same fallback.
    static func installEditorFallback() {
        MarkdownFontResolver.font = { name, size in
            NSFont(name: name, size: size).map { addingPersianFallback(to: $0) }
        }
        MarkdownFontResolver.derived = { font in
            addingPersianFallback(to: font, bold: font.fontDescriptor.symbolicTraits.contains(.bold))
        }
    }

    static var isBundledFontAvailable: Bool { family != nil }

    static func nsFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        if let family {
            // NSFontManager weights run 0...15; 5 is regular and 9 is bold.
            let managerWeight: Int
            switch weight {
            case ..<NSFont.Weight.regular: managerWeight = 3
            case ..<NSFont.Weight.medium: managerWeight = 5
            case ..<NSFont.Weight.semibold: managerWeight = 6
            case ..<NSFont.Weight.bold: managerWeight = 8
            default: managerWeight = 9
            }
            if let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: managerWeight, size: size) {
                return addingPersianFallback(to: font, bold: weight >= .semibold)
            }
        }
        return addingPersianFallback(to: .monospacedSystemFont(ofSize: size, weight: weight), bold: weight >= .semibold)
    }

    static func font(size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        Font(nsFont(size: size, weight: weight) as CTFont)
    }

    static var editorSize: CGFloat { NSFont.preferredFont(forTextStyle: .body).pointSize }
    /// The Markdown engine looks its base font up by PostScript name.
    static var editorFontName: String { nsFont(size: editorSize).fontName }

    private static func registerBundledFonts() -> String? {
        var folders: [URL] = []
        if let resources = Bundle.main.resourceURL { folders.append(resources.appendingPathComponent("Fonts")) }
        // `swift run` has no app bundle; read the checkout's copy instead.
        folders.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("assets/Fonts"))
        for folder in folders {
            let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { ["ttf", "otf"].contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            var found: String?
            for file in files {
                CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
                let descriptors = CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor] ?? []
                if found == nil, let first = descriptors.first {
                    found = CTFontDescriptorCopyAttribute(first, kCTFontFamilyNameAttribute) as? String
                }
            }
            if let found { return found }
        }
        return nil
    }
}
