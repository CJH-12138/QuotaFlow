import AppKit
import Combine
import SwiftUI
import WidgetKit
import FlowCore

extension Flow {
    var widgetSnapshot: WidgetSnapshot {
        let tool = badgeSource
        let usage = dayUsage(tool)
        let windows = (snapshot.quotas[tool]?.limits ?? []).map {
            WidgetSnapshot.Window(name:$0.label, remaining:$0.remaining, expiry:$0.resets ?? $0.expires)
        }
        let active = parallel.filter { $0.source == tool }
        let waiting = active.filter { $0.stage(now) == .waiting }.count
        return WidgetSnapshot(date:now, source:tool.rawValue, windows:windows,
                              tokens:usage.total > 0 ? countText(usage.total) : "—",
                              cache:cacheText(usage), active:active.count-waiting, pending:waiting)
    }
}

private struct LiveDesktopView: View {
    @EnvironmentObject var flow: Flow
    var body: some View {
        WidgetFace(data:flow.widgetSnapshot, medium:flow.dashboard.desktop == .medium, now:flow.now)
            .padding(18).frame(maxWidth:.infinity,maxHeight:.infinity)
            .background { GlassBackdrop(shape:RoundedRectangle(cornerRadius:24)) }
            .foregroundStyle(Color.ink)
            .preferredColorScheme(flow.appearance.scheme)
            .contentShape(Rectangle())
            .onTapGesture { flow.showStats() }
            .help("点击查看用量，拖动更改位置")
    }
}

@MainActor final class DesktopPanel {
    private let flow: Flow
    private var panel: NSPanel?
    private var subscription: AnyCancellable?
    private var size = DesktopSize.off
    private var lastWrite = Date.distantPast
    private var lastSource: AgentSource?
    private var queued = false

    init(flow: Flow) {
        self.flow = flow
        subscription = flow.objectWillChange.sink { [weak self] _ in
            guard let self, !self.queued else { return }
            self.queued = true
            DispatchQueue.main.async {
                self.queued = false
                self.sync()
            }
        }
        sync()
    }

    private func sync() {
        if size != flow.dashboard.desktop {
            size = flow.dashboard.desktop
            configurePanel()
        }
        guard !flow.loading, !flow.snapshot.indexing,
              lastSource != flow.badgeSource || Date().timeIntervalSince(lastWrite) >= 60 else { return }
        lastWrite = Date()
        lastSource = flow.badgeSource
        guard let url = WidgetSnapshot.file else { return }
        do {
            try JSONEncoder().encode(flow.widgetSnapshot).write(to:url, options:.atomic)
            WidgetCenter.shared.reloadTimelines(ofKind:"QuotaFlowSummary")
        } catch { flow.notify("桌面组件快照写入失败") }
    }

    private func configurePanel() {
        guard size != .off else { panel?.orderOut(nil); return }
        let visible = NSScreen.main?.visibleFrame ?? .zero
        let next = NSSize(width: size == .small ? 198 : 342, height:166)
        if panel == nil {
            let window = NSPanel(contentRect: NSRect(origin:.zero,size:next),
                styleMask:[.nonactivatingPanel,.borderless], backing:.buffered, defer:false)
            window.title = "QuotaFlow Desktop"
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hidesOnDeactivate = false
            window.isMovableByWindowBackground = true
            window.level = NSWindow.Level(rawValue:Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            window.collectionBehavior = [.canJoinAllSpaces,.stationary,.ignoresCycle]
            window.setFrameTopLeftPoint(NSPoint(x:visible.maxX-next.width-24,y:visible.maxY-30))
            window.setFrameAutosaveName("QuotaFlowDesktop")
            let host = NSHostingView(rootView:LiveDesktopView().environmentObject(flow))
            host.sizingOptions = []
            window.contentView = host
            panel = window
        }
        guard let panel else { return }
        let area = panel.screen?.visibleFrame ?? visible
        var origin = panel.frame.origin
        origin.x = max(area.minX, min(origin.x, area.maxX - next.width))
        origin.y = max(area.minY, min(origin.y, area.maxY - next.height))
        panel.setFrame(NSRect(origin:origin, size:next), display:true)
        panel.orderFrontRegardless()
    }
}
