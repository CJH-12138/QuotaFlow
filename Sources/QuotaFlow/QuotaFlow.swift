import SwiftUI
import AppKit
import FlowCore

@main
struct QuotaFlowApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let flow = Flow()
    private var panels: Panels?
    private var desktop: DesktopPanel?
    private var status: NSStatusItem!
    private var preferences: NSWindow?
    private var statistics: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        flow.settings = { [weak self] in self?.openSettings() }
        flow.showStats = { [weak self] in self?.openStats() }
        panels = Panels(flow: flow)
        desktop = DesktopPanel(flow: flow)
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "waveform.path.ecg.rectangle", accessibilityDescription: "余量 QuotaFlow")
        status.button?.toolTip = "余量 · QuotaFlow"
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        flow.start()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        flow.open()
        return true
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ name: String, _ action: Selector, _ key: String = "") {
            let item = menu.addItem(withTitle: name, action: action, keyEquivalent: key)
            item.target = self
        }
        menu.addItem(withTitle: "余量 · QuotaFlow", action: nil, keyEquivalent: "")
        for tool in AgentSource.allCases {
            let state = flow.snapshot.quotas[tool]?.limits.map {
                $0.label + ($0.valid(flow.now) ? " 剩余 \($0.remaining)%" : " 待更新")
            }.joined(separator: "   ")
            if let state, !state.isEmpty { menu.addItem(withTitle: tool.short + "  " + state, action: nil, keyEquivalent: "") }
        }
        menu.addItem(.separator())
        add(flow.expanded ? "收起灵动岛" : "展开灵动岛", #selector(toggle))
        add("切换项目…", #selector(projects))
        add("查看额度", #selector(quota))
        add("用量统计…", #selector(openStats))
        menu.addItem(.separator())
        add(flow.prefs.privacy ? "关闭隐私模式" : "开启隐私模式", #selector(privacy))
        add("设置…", #selector(openSettings), ",")
        menu.addItem(.separator())
        add("退出余量", #selector(quit), "q")
    }

    @objc private func toggle() { if flow.expanded { flow.collapse() } else { flow.open() } }
    @objc private func projects() { flow.openProjects() }
    @objc private func quota() { flow.open(.quota) }
    @objc private func privacy() { flow.prefs.privacy.toggle() }
    @objc private func quit() { NSApp.terminate(nil) }

    private func makeWindow<V: View>(_ title: String, resizable: Bool, view: V) -> NSWindow {
        let host = NSHostingController(rootView: view.environmentObject(flow))
        let window = NSWindow(contentViewController: host)
        window.title = title
        window.styleMask = resizable ? [.titled, .closable, .miniaturizable, .resizable] : [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    @objc private func openSettings() {
        if preferences == nil {
            preferences = makeWindow("余量设置", resizable: false, view: PreferencesView())
            preferences?.setContentSize(NSSize(width: 526, height: 465))
            preferences?.center()
        }
        flow.overSettings = true
        if flow.expanded { flow.collapse() }
        NSApp.activate(ignoringOtherApps: true)
        preferences?.makeKeyAndOrderFront(nil)
    }

    @objc private func openStats() {
        flow.collapse()
        if statistics == nil {
            statistics = makeWindow("用量统计 · 余量", resizable: true, view: StatsWindow())
            statistics?.isOpaque = false
            statistics?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.30)
            statistics?.setContentSize(NSSize(width: 888, height: 750))
            statistics?.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        statistics?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow == preferences { flow.overSettings = false }
    }
}
