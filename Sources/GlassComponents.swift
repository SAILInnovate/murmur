import SwiftUI
import AppKit

/// One palette for the whole app so the bar, the windows and the menu all feel like the same thing.
enum Palette {
    static let cyan = Color(red: 0.36, green: 0.82, blue: 1.00)
    static let violet = Color(red: 0.62, green: 0.50, blue: 1.00)
    static let pink = Color(red: 1.00, green: 0.45, blue: 0.62)
    static let mint = Color(red: 0.30, green: 0.90, blue: 0.68)
    static let rec = Color(red: 1.00, green: 0.36, blue: 0.44)
    static let amber = Color(red: 1.00, green: 0.68, blue: 0.26)

    static let spectrum = Gradient(colors: [cyan, violet, pink])
}

/// Real macOS behind-window blur (used as the base of our windows).
struct BehindWindowGlass: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

/// A card of real Liquid Glass. Pass a tint to colour it (orange for "needs attention").
struct LiquidGlassCard<Content: View>: View {
    var tint: Color? = nil
    var padding: CGFloat = 16
    let content: () -> Content

    init(tint: Color? = nil, padding: CGFloat = 16, @ViewBuilder content: @escaping () -> Content) {
        self.tint = tint
        self.padding = padding
        self.content = content
    }

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(
                tint.map { Glass.regular.tint($0.opacity(0.16)) } ?? Glass.regular,
                in: .rect(cornerRadius: 22)
            )
    }
}

/// A physical-looking key, so "Right ⌘" reads as a key you press rather than as text.
struct KeyCap: View {
    let label: String
    var accent: Color = Palette.cyan
    var size: CGFloat = 15

    var body: some View {
        Text(label)
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minWidth: 74)
            .glassEffect(.regular.tint(accent.opacity(0.22)), in: .rect(cornerRadius: 12))
    }
}

/// Murmur's mark: a glowing orb with three little sound bars.
struct MurmurEmblem: View {
    var size: CGFloat = 38
    var isActive: Bool = false
    var needsSetup: Bool = false

    private var orbColors: [Color] {
        if isActive { return [Palette.rec, Color(red: 0.98, green: 0.56, blue: 0.34)] }
        if needsSetup { return [Palette.amber, Color(red: 0.98, green: 0.48, blue: 0.24)] }
        return [Palette.cyan, Color(red: 0.46, green: 0.48, blue: 1.0)]
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: orbColors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .opacity(0.85)

            HStack(spacing: size * 0.075) {
                Capsule(style: .continuous).fill(.white.opacity(0.92))
                    .frame(width: size * 0.085, height: size * 0.24)
                Capsule(style: .continuous).fill(.white)
                    .frame(width: size * 0.09, height: size * 0.44)
                Capsule(style: .continuous).fill(.white.opacity(0.92))
                    .frame(width: size * 0.085, height: size * 0.24)
            }
        }
        .frame(width: size, height: size)
        .glassEffect(.regular.tint(orbColors[0].opacity(0.25)), in: .circle)
        .shadow(color: orbColors[0].opacity(0.35), radius: 10, x: 0, y: 3)
        .animation(.smooth(duration: 0.4), value: isActive)
        .animation(.smooth(duration: 0.4), value: needsSetup)
    }
}
