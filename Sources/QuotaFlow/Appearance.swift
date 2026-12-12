import AppKit
import SwiftUI

enum FlowAppearance: String, CaseIterable, Identifiable {
    case glass = "透明玻璃", system = "跟随系统", light = "浅色", dark = "深色"
    var id: Self { self }
    static let key = "flow-appearance-v1"
    static var saved: Self { UserDefaults.standard.string(forKey:key).flatMap(Self.init(rawValue:)) ?? .glass }
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark, .glass: .dark
        }
    }

    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .glass, .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

extension Color {
    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name:nil) { appearance in
            let rgb = appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
    static let ink = adaptive(0x142033,0xffffff)
    static let plate = adaptive(0xffffff,0x030914)
    static let sea = adaptive(0x00695e,0x70ffde)
    static let lavender = adaptive(0x6635aa,0xc6b4ff)
    static let salmon = adaptive(0xb42332,0xff8981)
    static let amber = adaptive(0x9d4a04,0xffb460)
    static let sky = adaptive(0x155ca7,0x83c3ff)
    static let successful = adaptive(0x127339,0x82f59a)
    static let clay = adaptive(0x9e4116,0xffab71)
    static let sapphire = adaptive(0x274da7,0x94b6ff)
}

/// Use one system glass layer per floating window. The tint only supplies contrast.
struct GlassBackdrop<S: Shape>: View {
    let shape: S
    @EnvironmentObject private var flow: Flow
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let glass = flow.appearance == .glass
        let light = scheme == .light
        let amount = 1.0 - flow.prefs.clarity
        let tint = (glass ? 0.19 : (light ? 0.63 : 0.69)) + (glass ? 0.60 : 0.27) * amount
        let base = opaque ? 1.0 : min(1.0, tint + (contrast == .increased ? 0.22 : 0))
        let edge = flow.prefs.edge
        ZStack {
            if !opaque { Color.clear.glassEffect(.clear, in: shape) }
            shape.fill(LinearGradient(colors: light
                ? [Color.white.opacity(min(1,base+0.13)), Color(red:0.9,green:0.95,blue:1).opacity(base)]
                : [Color(red:0.023,green:0.055,blue:0.105).opacity(min(1,base+0.08)),
                   Color(red:0.026,green:0.046,blue:0.112).opacity(base),
                   Color(red:0.11,green:0.16,blue:0.25).opacity(base)],
                startPoint:.topLeading, endPoint:.bottomTrailing))
            if glass && !opaque {
                shape.fill(LinearGradient(colors:[.white.opacity(0.14),.clear,.clear,.white.opacity(0.07)],
                                          startPoint:.topLeading, endPoint:.bottomTrailing))
            }
            shape.stroke(LinearGradient(colors:[.white.opacity(edge),Color.ink.opacity(edge * 0.25),
                                                .white.opacity(edge * 0.83),Color.ink.opacity(edge * 0.3)],
                                        startPoint:.topLeading, endPoint:.bottomTrailing),lineWidth:1.4)
        }.allowsHitTesting(false)
    }
}
