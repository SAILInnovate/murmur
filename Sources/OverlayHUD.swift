import SwiftUI
import AppKit

// MARK: - State

enum HUDPhase: Equatable {
    case hidden
    case idle(label: String)
    case listening(kind: ActiveSessionKind, hint: String)
    case finishing
    case toast(text: String, isError: Bool)
}

/// Holds the live microphone level. Deliberately a plain class (not @Published): the waveform reads it
/// 60× a second on its own clock, so audio never forces the whole bar to re-render or re-animate.
final class HUDLevelMeter {
    var level: Float = 0
}

@MainActor
final class OverlayHUDModel: ObservableObject {
    @Published var phase: HUDPhase = .hidden
    @Published var transcript: String = ""
    let meter = HUDLevelMeter()
    var onPillClicked: (() -> Void)?
}

// MARK: - View

struct OverlayHUDView: View {
    @ObservedObject var model: OverlayHUDModel
    @Namespace private var glassNamespace

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear

            if model.phase != .hidden {
                GlassEffectContainer(spacing: 28) {
                    bar
                }
                .padding(.top, 8)
                .transition(.scale(scale: 0.45, anchor: .top).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(duration: 0.55, bounce: 0.30), value: model.phase)
        .animation(.smooth(duration: 0.28), value: model.transcript)
    }

    private var bar: some View {
        content
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .glassEffect(glass, in: .rect(cornerRadius: 26))
            .glassEffectID("bar", in: glassNamespace)
            .shadow(color: .black.opacity(0.22), radius: 18, x: 0, y: 8)
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .hidden:
            EmptyView()

        case .idle(let label):
            IdlePill(label: label, tint: Palette.mint) { model.onPillClicked?() }
                .transition(.opacity.combined(with: .scale(scale: 0.9)))

        case .listening(_, let hint):
            ListeningContent(transcript: model.transcript, hint: hint, meter: model.meter)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))

        case .finishing:
            HStack(spacing: 11) {
                SpinnerArc()
                Text(model.transcript.isEmpty ? "Typing it in…" : model.transcript)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .contentTransition(.identity)
                    .frame(maxWidth: 260, alignment: .leading)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.94)))

        case .toast(let text, let isError):
            HStack(spacing: 9) {
                Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isError ? Palette.amber : Palette.mint)
                    .symbolEffect(.bounce, value: text)
                Text(text)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .frame(maxWidth: 330, alignment: .leading)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.94)))
        }
    }

    private var glass: Glass {
        switch model.phase {
        case .hidden: return .regular
        case .idle: return .regular.interactive()
        case .listening: return .regular.tint(Palette.violet.opacity(0.16))
        case .finishing: return .regular.tint(Palette.cyan.opacity(0.14))
        case .toast(_, let isError): return .regular.tint((isError ? Palette.amber : Palette.mint).opacity(0.26))
        }
    }

    private var horizontalPadding: CGFloat {
        switch model.phase {
        case .idle: return 13
        default: return 17
        }
    }

    private var verticalPadding: CGFloat {
        switch model.phase {
        case .idle: return 6
        case .listening: return 12
        default: return 11
        }
    }
}

// MARK: - Pieces

private struct IdlePill: View {
    let label: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                BreathingDot(color: tint)
                Text(label)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct BreathingDot: View {
    let color: Color

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let breathe = CGFloat((sin(t * 1.8) + 1) / 2)
            Circle()
                .fill(color)
                .frame(width: 6.5, height: 6.5)
                .shadow(color: color.opacity(0.5 + 0.4 * breathe), radius: 3 + 3 * breathe)
                .scaleEffect(0.92 + 0.14 * breathe)
        }
        .frame(width: 9, height: 9)
    }
}

private struct ListeningContent: View {
    let transcript: String
    let hint: String
    let meter: HUDLevelMeter

    var body: some View {
        HStack(spacing: 14) {
            RecordingOrb(meter: meter)

            VStack(alignment: .leading, spacing: 3) {
                if transcript.isEmpty {
                    Text("Listening…")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                } else {
                    Text(transcript)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .truncationMode(.head)
                        .contentTransition(.identity)
                }
                Text(hint)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.58))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            LiquidWaveform(meter: meter)
                .frame(width: 46, height: 26)
        }
        .frame(width: 340)
    }
}

/// Smooths the raw microphone level: quick to rise, slow to fall — which is what makes motion feel organic.
private final class LevelSmoother {
    private var value: CGFloat = 0

    func step(_ raw: Float) -> CGFloat {
        let target = CGFloat(pow(Double(max(0, min(1, raw))), 0.75))
        let rate: CGFloat = target > value ? 0.45 : 0.09
        value += (target - value) * rate
        return value
    }
}

private struct RecordingOrb: View {
    let meter: HUDLevelMeter
    @State private var smoother = LevelSmoother()

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let level = smoother.step(meter.level)
            let breathe = CGFloat((sin(t * 2.6) + 1) / 2)

            ZStack {
                Circle()
                    .fill(Palette.rec.opacity(0.14 + 0.10 * breathe))
                    .scaleEffect(1.0 + level * 0.6 + breathe * 0.06)
                Circle()
                    .fill(Palette.rec.opacity(0.30))
                    .scaleEffect(0.66 + level * 0.30)
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Palette.rec, Color(red: 1.0, green: 0.56, blue: 0.36)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 11, height: 11)
                    .shadow(color: Palette.rec.opacity(0.9), radius: 5 + 3 * level)
            }
            .frame(width: 32, height: 32)
        }
        .frame(width: 32, height: 32)
    }
}

private struct LiquidWaveform: View {
    let meter: HUDLevelMeter
    @State private var smoother = LevelSmoother()

    private let weights: [CGFloat] = [0.34, 0.58, 0.84, 1.0, 0.80, 0.96, 0.66, 0.46, 0.30]

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let level = smoother.step(meter.level)

            Canvas { context, size in
                let count = weights.count
                let gap: CGFloat = 2.6
                let barWidth = (size.width - gap * CGFloat(count - 1)) / CGFloat(count)
                let shading = GraphicsContext.Shading.linearGradient(
                    Palette.spectrum,
                    startPoint: CGPoint(x: 0, y: size.height),
                    endPoint: CGPoint(x: size.width, y: 0)
                )

                for index in 0..<count {
                    let wobble = CGFloat((sin(t * 6.2 + Double(index) * 0.9) + 1) / 2)
                    let resting = 0.10 + 0.05 * wobble
                    let amplitude = min(1, resting + level * weights[index] * (0.55 + 0.45 * wobble))
                    let height = max(barWidth, size.height * amplitude)
                    let rect = CGRect(
                        x: CGFloat(index) * (barWidth + gap),
                        y: (size.height - height) / 2,
                        width: barWidth,
                        height: height
                    )
                    context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2), with: shading)
                }
            }
        }
        .shadow(color: Palette.violet.opacity(0.45), radius: 5)
    }
}

private struct SpinnerArc: View {
    var body: some View {
        TimelineView(.animation) { timeline in
            let period = 0.9
            let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
            Circle()
                .trim(from: 0.06, to: 0.78)
                .stroke(
                    AngularGradient(gradient: Palette.spectrum, center: .center),
                    style: StrokeStyle(lineWidth: 2.6, lineCap: .round)
                )
                .rotationEffect(.degrees(phase * 360))
        }
        .frame(width: 18, height: 18)
    }
}

// MARK: - Window controller

@MainActor
final class OverlayHUDController {
    let model = OverlayHUDModel()
    private var panel: NSPanel?
    private var dismissWorkItem: DispatchWorkItem?
    private var resizeWorkItem: DispatchWorkItem?

    /// Big transparent stage used while the bar is animating / showing text. Click-through.
    private let stageSize = CGSize(width: 460, height: 150)

    private var idleEnabled = true
    private var idleLabel = "Tap Right ⌥"

    var meter: HUDLevelMeter { model.meter }

    var onPillClicked: (() -> Void)? {
        didSet { model.onPillClicked = onPillClicked }
    }

    // MARK: Public API

    /// The resting bar is OFF by default — Murmur is invisible until you dictate.
    func updateIdleAppearance(showIdlePill: Bool, holdLabel: String?, toggleLabel: String?) {
        idleEnabled = showIdlePill
        switch (holdLabel, toggleLabel) {
        case let (hold?, toggle?): idleLabel = "Hold \(hold) · Tap \(toggle)"
        case let (hold?, nil): idleLabel = "Hold \(hold)"
        case let (nil, toggle?): idleLabel = "Tap \(toggle)"
        case (nil, nil): idleLabel = "Murmur"
        }

        switch model.phase {
        case .hidden, .idle:
            restoreRestingState()
        case .listening, .finishing, .toast:
            break
        }
    }

    func showListening(kind: ActiveSessionKind, shortcutLabel: String) {
        dismissWorkItem?.cancel()
        model.transcript = ""
        model.meter.level = 0
        let hint = kind == .hold
            ? "Release \(shortcutLabel) to insert · Esc cancels"
            : "Tap \(shortcutLabel) again to insert · Esc cancels"
        present(.listening(kind: kind, hint: hint))
    }

    func updateTranscript(_ text: String) {
        guard case .listening = model.phase else { return }
        model.transcript = text
    }

    func showFinishing() {
        dismissWorkItem?.cancel()
        present(.finishing)
    }

    func showToast(_ message: String, isError: Bool, duration: TimeInterval = 1.2) {
        dismissWorkItem?.cancel()
        present(.toast(text: message, isError: isError))

        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in self?.restoreRestingState() }
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    func restoreRestingState() {
        dismissWorkItem?.cancel()
        if idleEnabled {
            present(.idle(label: idleLabel))
        } else {
            present(.hidden)
        }
    }

    // MARK: Panel handling

    private func present(_ phase: HUDPhase) {
        resizeWorkItem?.cancel()
        ensurePanel()
        guard let panel else { return }

        switch phase {
        case .hidden:
            model.phase = .hidden
            scheduleAfterAnimation { [weak self] in self?.panel?.orderOut(nil) }

        case .idle:
            let small = smallSize(for: phase)
            if panel.isVisible && model.phase != .hidden && isStage(panel.frame.size) {
                // Coming back from the big stage: let the bar finish shrinking, then trim the window
                // so the empty area never blocks clicks on whatever is underneath.
                model.phase = phase
                scheduleAfterAnimation { [weak self] in
                    guard let self, let panel = self.panel else { return }
                    self.place(panel, size: small, interactive: true)
                }
            } else {
                place(panel, size: small, interactive: true)
                model.phase = phase
            }
            panel.orderFrontRegardless()

        case .listening, .finishing, .toast:
            place(panel, size: stageSize, interactive: false)
            panel.orderFrontRegardless()
            model.phase = phase
        }
    }

    private func scheduleAfterAnimation(_ block: @escaping () -> Void) {
        let work = DispatchWorkItem(block: block)
        resizeWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
    }

    private func isStage(_ size: CGSize) -> Bool {
        abs(size.width - stageSize.width) < 1 && abs(size.height - stageSize.height) < 1
    }

    private func smallSize(for phase: HUDPhase) -> CGSize {
        let text: String
        if case .idle(let label) = phase { text = label } else { text = "" }
        let font = NSFont.systemFont(ofSize: 11, weight: .medium)
        let textWidth = (text as NSString).size(withAttributes: [.font: font]).width
        // dot + gap + text + pill padding + room for the glass shadow
        return CGSize(width: ceil(textWidth) + 9 + 8 + 26 + 40, height: 50)
    }

    private func ensurePanel() {
        guard panel == nil else { return }

        let hosting = NSHostingController(rootView: OverlayHUDView(model: model))
        hosting.sizingOptions = []

        let newPanel = NSPanel(
            contentRect: NSRect(origin: .zero, size: stageSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.contentViewController = hosting
        newPanel.appearance = NSAppearance(named: .darkAqua)
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = false
        newPanel.level = .statusBar
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        newPanel.isMovable = false
        newPanel.hidesOnDeactivate = false
        panel = newPanel
    }

    private func place(_ panel: NSPanel, size: CGSize, interactive: Bool) {
        panel.ignoresMouseEvents = !interactive

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else { return }

        let visible = screen.visibleFrame
        let frame = NSRect(
            x: visible.midX - size.width / 2,
            y: visible.maxY - size.height,   // hangs just under the menu bar / notch, Dynamic-Island style
            width: size.width,
            height: size.height
        )
        panel.setFrame(frame, display: true)
    }
}
