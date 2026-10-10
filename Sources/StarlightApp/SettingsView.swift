import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Window background").font(StarlightFont.font(size: 13, weight: .medium))
            HStack(spacing: 10) {
                Text("Glass").font(StarlightFont.font(size: 11)).foregroundStyle(.secondary)
                Slider(value: $settings.backgroundOpacity, in: 0...1)
                    .accessibilityLabel("Window background opacity")
                Text("Solid").font(StarlightFont.font(size: 11)).foregroundStyle(.secondary)
            }
            Text("Drag toward Solid if the see-through window is distracting.")
                .font(StarlightFont.font(size: 11)).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 380)
    }
}

@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static func show(settings: AppSettings) {
        if window == nil {
            let created = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            created.title = "Settings"
            created.isReleasedWhenClosed = false
            created.contentView = NSHostingView(rootView: SettingsView(settings: settings))
            created.setContentSize(created.contentView!.fittingSize)
            created.center()
            window = created
        }
        window?.makeKeyAndOrderFront(nil)
    }
}
