import SwiftUI
import ServiceManagement
import FlowCore

struct PreferencesView: View {
    @EnvironmentObject var flow: Flow
    @State private var tab = "布局"
    @State private var serviceMessage = ""
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var askOutput = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("设置", selection: $tab) {
                    ForEach(["布局", "外观", "内容", "监控", "数据源", "通用"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 344)
                Spacer()
                Button("恢复默认") { flow.prefs = Preferences(); flow.dashboard = DashboardSettings(); flow.appearance = .glass }
                    .help("恢复浮岛设置，保留系统登录项状态")
            }.padding(.horizontal, 22).padding(.top, 17).padding(.bottom, 7)
            Form {
                switch tab {
                case "布局": layout
                case "外观": appearance
                case "内容": content
                case "监控": dashboard
                case "数据源": diagnostics
                default: general
                }
            }.formStyle(.grouped)
                .toggleStyle(.switch).controlSize(.small)
        }
        .frame(width: 526, height: 465)
        .preferredColorScheme(flow.appearance.scheme)
        .alert("在浮岛显示命令输出片段？", isPresented: $askOutput) {
            Button("取消", role: .cancel) {}
            Button("允许显示") { flow.prefs.showOutput = true }
        } message: {
            Text("开启后，本地命令的前 600 个字符可能出现在屏幕上。自动遮盖无法保证识别所有私密内容。")
        }
    }

    @ViewBuilder private var layout: some View {
        Section {
            Picker("收起显示", selection: $flow.prefs.mode) {
                ForEach(DisplayMode.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented)
            Toggle("收起时智能伸缩", isOn: $flow.prefs.smart)
            if flow.prefs.smart {
                slider("最小宽度", $flow.prefs.minimum, 280...700)
                    .onChange(of: flow.prefs.minimum) { _, v in if v > flow.prefs.maximum { flow.prefs.maximum = v } }
                slider("最大宽度", $flow.prefs.maximum, 330...900)
                    .onChange(of: flow.prefs.maximum) { _, v in if v < flow.prefs.minimum { flow.prefs.minimum = v } }
            } else {
                slider("收起宽度", $flow.prefs.compact, 280...900)
            }
            slider("展开宽度", $flow.prefs.width, 420...1000)
            slider("展开高度上限", $flow.prefs.height, 260...900)
            Toggle("显示额度胶囊", isOn: $flow.prefs.showBadge)
            if flow.prefs.showBadge { slider("胶囊宽度", $flow.prefs.badge, 160...480) }
        } footer: {
            Text("拖动浮岛两侧调宽，双击恢复默认。刘海区域会自动留空。").font(.caption)
        }
    }

    @ViewBuilder private var appearance: some View {
        Section {
            Picker("外观", selection: $flow.appearance) {
                ForEach(FlowAppearance.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            Picker("浮岛形态", selection: $flow.prefs.pill) {
                Text("自动适配刘海").tag(false)
                Text("悬浮胶囊").tag(true)
            }
            Picker("运行状态球", selection: $flow.prefs.effect) {
                ForEach(Effect.allCases, id: \.self) { Text($0.label) }
            }.pickerStyle(.segmented)
            Toggle("启用动效", isOn: $flow.prefs.animate)
            slider("动效与滚动速度", $flow.prefs.speed, 0.3...2, step: 0.1, unit: "×")
            slider("玻璃通透度", $flow.prefs.clarity, 0...1, step: 0.01, unit: "%")
            slider("边缘高光", $flow.prefs.edge, 0...1, step: 0.01, unit: "%")
            slider("展开圆角", $flow.prefs.radius, 12...44)
        } footer: {
            Text("系统开启“减少动态效果”时会暂停文字滚动、状态球和伸缩动画。")
        }
    }

    @ViewBuilder private var content: some View {
        Section {
            Toggle("隐私模式", isOn: $flow.prefs.privacy)
        } footer: { Text("隐藏项目名、公开进度、命令片段、积分和用量分布。") }
        Section {
            Toggle("项目名", isOn: $flow.prefs.showProject).disabled(flow.prefs.privacy)
            Toggle("任务耗时", isOn: $flow.prefs.showElapsed)
            Toggle("最新公开进度", isOn: $flow.prefs.showSummary).disabled(flow.prefs.privacy)
            Toggle("本轮 Token", isOn: $flow.prefs.showTokens)
            Toggle("请求输出速度", isOn: $flow.prefs.showSpeed)
            Toggle("子任务入口", isOn: $flow.prefs.showChildren)
            Toggle("命令输出片段", isOn: Binding(get: { flow.prefs.showOutput }, set: { value in
                if value { askOutput = true } else { flow.prefs.showOutput = false }
            })).disabled(flow.prefs.privacy)
        }
    }

    @ViewBuilder private var general: some View {
        Section {
            Toggle("悬停展开，移开收起", isOn: $flow.prefs.hover)
            Toggle("任务状态和低额度提醒", isOn: $flow.prefs.alert)
            Picker("显示器", selection: $flow.prefs.display) {
                Text("主显示器").tag("")
                ForEach(NSScreen.screens, id: \.screenID) { screen in
                    Text(screen.localizedName).tag(screen.screenID)
                }
            }
            Toggle("登录时启动", isOn: Binding(get: { atLogin }, set: setLogin))
            if !serviceMessage.isEmpty { Text(serviceMessage).foregroundStyle(Color.amber) }
        }
    }

    @ViewBuilder private var dashboard: some View {
        Section {
            Toggle("任务结束后接续未完成任务", isOn: $flow.dashboard.next)
            Text("结算保留 3 秒，优先选择当前范围内待确认的会话。右键会话可设为优先。")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section("收起时的胶囊") {
            Toggle("显示胶囊", isOn: $flow.prefs.showBadge)
            Picker("指标组合", selection: $flow.dashboard.mode) {
                ForEach(CapsuleMode.allCases, id: \.self) { Text($0.rawValue) }
            }
            if flow.dashboard.mode == .custom {
                ForEach(Array(flow.dashboard.custom.indices), id: \.self) { index in
                    Picker("指标 " + String(index + 1), selection: Binding(get: {
                        flow.dashboard.custom.indices.contains(index) ? flow.dashboard.custom[index] : .quota
                    }, set: { v in
                        if flow.dashboard.custom.indices.contains(index) { flow.dashboard.custom[index] = v }
                    })) {
                        ForEach(CapsuleMetric.allCases.filter {
                            !flow.dashboard.custom.contains($0) || flow.dashboard.custom.firstIndex(of:$0) == index
                        }, id: \.self) { Text($0.rawValue) }
                    }
                }
                Button(flow.dashboard.custom.count == 2 ? "添加第三项" : "移除第三项") {
                    if flow.dashboard.custom.count > 2 { flow.dashboard.custom.removeLast() }
                    else if let next = CapsuleMetric.allCases.first(where: { !flow.dashboard.custom.contains($0) }) {
                        flow.dashboard.custom.append(next)
                    }
                }
            }
        }
        Section("桌面") {
            Picker("实时桌面面板", selection: $flow.dashboard.desktop) {
                ForEach(DesktopSize.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented)
            Text(WidgetSnapshot.file == nil ? "桌面面板可拖动，点击查看完整分析。" :
                 "桌面面板随本机记录刷新。也可在系统「编辑小组件」中添加余量，系统决定刷新频率。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var diagnostics: some View {
        Section("本地数据") {
            ForEach(AgentSource.allCases) { tool in
                SourceHealth(tool: tool)
            }
            Button("重新检查") { flow.refresh(force: true) }
            Text("本地只读，按本机日期汇总。不同工具的订阅额度分别显示。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    func setLogin(_ value: Bool) {
        let service = SMAppService.mainApp
        do {
            if value { try service.register() } else { try service.unregister() }
            serviceMessage = service.status == .requiresApproval ? "请在系统设置的登录项中允许启动。" : ""
        } catch { serviceMessage = error.localizedDescription }
        atLogin = service.status == .enabled
    }

    func slider(_ name: String, _ binding: Binding<Double>, _ limits: ClosedRange<Double>,
                step: Double = 1, unit: String = "pt") -> some View {
        HStack(spacing: 12) {
            Text(name).frame(width: 96, alignment: .leading)
            Slider(value: Binding(get: { binding.wrappedValue }, set: { value in
                binding.wrappedValue = (value / step).rounded() * step
            }), in: limits)
            let v = binding.wrappedValue
            Text(unit == "×" ? String(format: "%.1f×", v) : "\(Int((unit == "%" ? v * 100 : v).rounded())) \(unit)")
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 66, alignment: .trailing)
        }
    }
}

private struct SourceHealth: View {
    @EnvironmentObject var flow: Flow
    let tool: AgentSource
    var body: some View {
        let records = flow.snapshot.sessions.filter { $0.source == tool }
        let metered = records.filter { !$0.days.isEmpty }.count
        let quota = flow.snapshot.quotas[tool]
        let issue = flow.snapshot.issues[tool]
        let status = records.isEmpty ? "无记录" : records.allSatisfy(\.historyOnly) ? "仅历史索引" : "\(records.count) 条记录"
        VStack(alignment:.leading, spacing:6) {
            HStack {
                ClientIcon(source:tool)
                Text(tool.rawValue).fontWeight(.semibold)
                Spacer()
                if let date = records.map(\.updated).max(), date > .distantPast {
                    Text("最近记录 " + date.formatted(.dateTime.month().day().hour().minute())).foregroundStyle(.secondary)
                }
            }
            HStack {
                Text("会话 · " + status)
                Spacer()
                Text(metered == 0 ? "用量 · 暂无" : "用量 · \(metered) 条")
                Spacer()
                Text("额度 · " + (quota.map { $0.limits.contains(where: { $0.valid(flow.now) }) ? "有效" : "待更新" } ?? "暂无快照"))
            }.font(.caption)
            if let issue { Text(issue).font(.caption).foregroundStyle(Color.amber) }
            if tool == .claude && quota != nil { Text("额度来自 Claude 桌面账户，CLI 账号可能不同").font(.caption).foregroundStyle(.secondary) }
        }
    }
}
