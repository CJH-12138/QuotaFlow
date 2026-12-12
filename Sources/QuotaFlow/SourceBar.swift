import SwiftUI
import FlowCore

extension AgentSource {
    var accent: Color {
        switch self {
        case .codex: .sea
        case .dsh: .sapphire
        case .claude: .clay
        case .antigravity: .sky
        }
    }
}

struct SourceBar: View {
    @EnvironmentObject var flow: Flow
    @Namespace private var mark
    var standalone = false
    private var width: Double { standalone ? 590 : flow.expandedWidth }

    var body: some View {
        HStack(spacing: 2) {
            option(nil)
            ForEach(AgentSource.allCases) { source in option(source) }
        }
        .padding(3)
        .background(Color.plate.opacity(0.24), in: Capsule())
        .overlay(Capsule().stroke(Color.ink.opacity(0.12), lineWidth: 0.7))
        .animation(flow.motion ? .snappy(duration: 0.25) : nil, value: flow.source)
    }

    private func option(_ tool: AgentSource?) -> some View {
        let selected = flow.source == tool
        let color = tool?.accent ?? .ink
        let label = (width < 600 ? tool?.short : tool?.rawValue) ?? "全部"
        let count = flow.board.roots.filter {
            (tool == nil || $0.source == tool) && (flow.board.project == nil || $0.projectID == flow.board.project)
        }.count
        return Button { flow.chooseSource(tool) } label: {
            HStack(spacing: 4) {
                if let tool {
                    ClientIcon(source: tool, size: width >= 480 ? 19 : 16)
                } else {
                    Image(systemName: "square.grid.2x2.fill").font(.system(size: 11, weight: .semibold))
                }
                if tool == nil || width > 459 || selected {
                    Text(label).fontWeight(selected ? .semibold : .medium)
                    .lineLimit(1).minimumScaleFactor(0.78)
                }
                if flow.page == .task && width >= 600 {
                    Text("\(count)").font(.system(size: 10)).monospacedDigit().opacity(0.72)
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(selected ? color : Color.ink.opacity(0.85))
            .frame(maxWidth: .infinity, minHeight: 28)
            .background {
                if selected {
                    Capsule().fill(color.opacity(0.16))
                        .overlay(Capsule().stroke(color.opacity(0.32), lineWidth: 0.7))
                        .matchedGeometryEffect(id: "source", in: mark)
                }
            }.contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityLabel(label).accessibilityAddTraits(selected ? .isSelected : [])
        .help(label + " · \(count) 个主会话")
    }
}
