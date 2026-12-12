import SwiftUI
import FlowCore

struct ProjectButton: View {
    @EnvironmentObject var flow: Flow

    var body: some View {
        Button {
            withAnimation(flow.motion ? .snappy(duration: 0.2) : nil) { flow.projectMenu.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: flow.board.project == nil ? "square.grid.2x2" : "folder.fill")
                    .font(.system(size: 13)).foregroundStyle(Color.sea)
                Text(flow.projectName).fontWeight(.semibold).truncationMode(.middle).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(flow.projectMenu ? 180 : 0)).opacity(0.8)
            }
            .frame(maxWidth: max(92, (flow.expandedWidth - flow.notch) / 2 - 28), minHeight: 30, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("项目，" + flow.projectName)
        .help(flow.projectName + " · 切换项目")
    }
}

struct ProjectMenu: View {
    @EnvironmentObject var flow: Flow

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        ScrollView {
            VStack(spacing: 0) {
                option("全部项目", key: nil, count: flow.board.roots.count)
                ForEach(flow.projects) { project in
                    option(flow.projectLabel(project.id), key: project.id, count: project.sessions.count)
                }
            }.padding(7)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: min(282, flow.width - 62), height: flow.menuHeight)
        .background(Color.plate.opacity(0.83), in: shape)
        .glassEffect(.regular, in: shape)
        .clipShape(shape)
        .overlay(shape.stroke(Color.ink.opacity(0.24), lineWidth: 0.7).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.43), radius: 16, y: 8)
    }

    private func option(_ label: String, key: String?, count: Int) -> some View {
        let checked = flow.board.project == key
        return Button { flow.chooseProject(key) } label: {
            HStack(spacing: 9) {
                Image(systemName: checked ? "checkmark" : (key == nil ? "square.grid.2x2" : "folder"))
                    .font(.system(size: 12, weight: .semibold)).frame(width: 17)
                Text(label).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("\(count)").font(.caption.monospacedDigit()).opacity(0.8)
            }
            .foregroundStyle(checked ? Color.sea : .ink)
            .padding(.horizontal, 10).frame(height: 36)
            .background(checked ? Color.sea.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 11))
            .contentShape(Rectangle())
        }.accessibilityLabel("选择项目 " + label).accessibilityAddTraits(checked ? .isSelected : [])
    }
}
