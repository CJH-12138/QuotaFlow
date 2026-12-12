import AppKit
import SwiftUI
import FlowCore

struct ClientIcon: View {
    @Environment(\.colorScheme) private var scheme
    let source: AgentSource
    var size: CGFloat = 16

    // Load once. Keep the official colors and alpha, including the white ChatGPT mark.
    private static let marks: [AgentSource: NSImage] = [
        AgentSource.codex: "ChatGPT", .claude: "Claude", .antigravity: "Antigravity", .dsh: "DeepSeek"
    ].compactMapValues { name in
        Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "Marks")
            .flatMap(NSImage.init(contentsOf:))
    }

    var body: some View {
        if let mark = Self.marks[source] {
            Image(nsImage: mark).renderingMode(.original).resizable()
                .interpolation(.high).scaledToFit().frame(width: size, height: size)
                .shadow(color:scheme == .light && (source == .codex || source == .dsh) ? Color.black.opacity(0.86) : .clear, radius:0.85, y:0.35)
                .accessibilityHidden(true)
        }
    }
}
