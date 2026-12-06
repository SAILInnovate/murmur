import SwiftUI
import AppKit

struct SetupWindowView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var permissions: PermissionManager
    @ObservedObject var appState: AppStatusModel

    let onStartRecordingShortcut: (RecordingTarget) -> Void
    let onCancelRecordingShortcut: () -> Void
    let onTestVoiceNow: () -> Void

    /// Which shortcut's "pick a key" panel is open.
    @State private var choosing: RecordingTarget? = nil
    @State private var showMoreOptions = false

    var body: some View {
        ZStack {
            BehindWindowGlass(material: .underWindowBackground, blendingMode: .behindWindow)
                .ignoresSafeArea()

            RadialGradient(
                colors: [Palette.cyan.opacity(0.14), Palette.violet.opacity(0.08), .clear],
                center: .topLeading,
                startRadius: 10,
                endRadius: 420
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header

                    if !permissions.allGranted {
                        permissionsCard
                    }

                    shortcutsCard
                    tryItCard
                    moreOptionsCard

                    Text("You can close this window — Murmur keeps working from the menu bar. Press ⌘W to close.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 22)
                .padding(.top, 40)       // room for the window's close / minimise buttons
                .padding(.bottom, 22)
            }
            .scrollIndicators(.hidden)
        }
        .frame(width: 520, height: 640)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 14) {
            MurmurEmblem(size: 46, isActive: appState.isDictating, needsSetup: !permissions.allGranted)

            VStack(alignment: .leading, spacing: 3) {
                Text("Murmur")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                Text(headerSubtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            statusChip
        }
    }

    private var headerSubtitle: String {
        if !permissions.allGranted { return "Two quick steps and you can talk instead of type." }
        return "Talk instead of type — in any app."
    }

    private var statusChip: some View {
        let ready = permissions.allGranted && (appState.hotkeyActive)
        return HStack(spacing: 6) {
            Circle()
                .fill(ready ? Palette.mint : Palette.amber)
                .frame(width: 7, height: 7)
            Text(ready ? "Ready" : "Setup needed")
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .glassEffect(.regular.tint((ready ? Palette.mint : Palette.amber).opacity(0.2)), in: .capsule)
    }

    // MARK: Permissions

    private var permissionsCard: some View {
        LiquidGlassCard(tint: Palette.amber) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Allow three things")
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))

                permissionRow(
                    icon: "mic.fill",
                    title: "Microphone",
                    why: "So Murmur can hear you. It only listens while you hold or tap your key.",
                    granted: permissions.microphoneGranted,
                    action: { permissions.requestMicrophone() }
                )
                permissionRow(
                    icon: "text.bubble.fill",
                    title: "Speech Recognition",
                    why: "Turns your voice into text using Apple's built-in engine.",
                    granted: permissions.speechGranted,
                    action: { permissions.requestSpeechRecognition() }
                )
                permissionRow(
                    icon: "keyboard.fill",
                    title: "Accessibility",
                    why: permissions.accessibilityGranted
                        ? "Lets Murmur notice your key and type the text for you."
                        : "Lets Murmur notice your key and type the text for you. Switch Murmur on in the list that opens. If it's already there, remove it with “−” and add it again.",
                    granted: permissions.accessibilityGranted,
                    action: { permissions.requestAccessibility() }
                )
            }
        }
    }

    private func permissionRow(
        icon: String,
        title: String,
        why: String,
        granted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : icon)
                .font(.system(size: 15))
                .foregroundStyle(granted ? Palette.mint : Palette.amber)
                .frame(width: 22)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(why)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if granted {
                Text("On")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            } else {
                Button("Allow", action: action)
                    .buttonStyle(.glassProminent)
                    .controlSize(.small)
            }
        }
    }

    // MARK: Shortcuts

    private var shortcutsCard: some View {
        LiquidGlassCard {
            VStack(alignment: .leading, spacing: 16) {
                Text("How to dictate")
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))

                shortcutRow(
                    target: .toggle,
                    keyLabel: settings.toggleShortcut?.shortLabel ?? "Off",
                    accent: Palette.violet,
                    title: "Tap to start, tap to finish",
                    explanation: "Tap once, speak for as long as you like, tap again and your words are typed where your cursor is."
                )

                Divider().opacity(0.35)

                shortcutRow(
                    target: .hold,
                    keyLabel: settings.holdShortcut?.shortLabel ?? "Off",
                    accent: Palette.cyan,
                    title: "Hold to talk (optional)",
                    explanation: "Hold a key while you speak, let go to insert. Off by default — you only need the tap key."
                )

                HStack(spacing: 6) {
                    Image(systemName: "escape")
                        .font(.system(size: 11))
                    Text("Changed your mind mid-sentence? Press Esc and nothing gets typed.")
                        .font(.system(size: 11.5))
                }
                .foregroundStyle(.secondary)
            }
        }
    }

    private func shortcutRow(
        target: RecordingTarget,
        keyLabel: String,
        accent: Color,
        title: String,
        explanation: String
    ) -> some View {
        let isRecording = appState.recordingTarget == target
        let isChoosing = choosing == target

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 14) {
                KeyCap(label: keyLabel, accent: accent)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    Text(explanation)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                Button(isChoosing || isRecording ? "Done" : (keyLabel == "Off" ? "Turn on" : "Change")) {
                    if isRecording { onCancelRecordingShortcut() }
                    withAnimation(.smooth(duration: 0.25)) {
                        choosing = isChoosing || isRecording ? nil : target
                    }
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }

            if isRecording {
                recordingBanner
            } else if isChoosing {
                keyChooser(for: target)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var recordingBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "keyboard")
                .foregroundStyle(Palette.cyan)
            Text("Press the key you want now — a single key like ⌥, or two together. Esc cancels.")
                .font(.system(size: 11.5))
            Spacer(minLength: 0)
        }
        .padding(10)
        .glassEffect(.regular.tint(Palette.cyan.opacity(0.2)), in: .rect(cornerRadius: 12))
    }

    private func keyChooser(for target: RecordingTarget) -> some View {
        let current: TriggerShortcut? = target == .hold ? settings.holdShortcut : settings.toggleShortcut
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(TriggerShortcut.presets) { preset in
                Button {
                    if target == .hold {
                        settings.setHoldShortcut(preset.shortcut)
                    } else {
                        settings.setToggleShortcut(preset.shortcut)
                    }
                    withAnimation(.smooth(duration: 0.25)) { choosing = nil }
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: current == preset.shortcut ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(current == preset.shortcut ? Palette.cyan : Color.secondary.opacity(0.6))
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(preset.name).font(.system(size: 12.5, weight: .semibold))
                            Text(preset.detail)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Divider().opacity(0.3).padding(.vertical, 2)

            Button {
                onStartRecordingShortcut(target)
            } label: {
                Label("Use a different key…", systemImage: "keyboard")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.vertical, 5)
                    .padding(.horizontal, 8)
            }
            .buttonStyle(.plain)

            if current != nil {
                Button {
                    if target == .hold { settings.setHoldShortcut(nil) } else { settings.setToggleShortcut(nil) }
                    withAnimation(.smooth(duration: 0.25)) { choosing = nil }
                } label: {
                    Label("Turn this off", systemImage: "xmark.circle")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.vertical, 5)
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 14))
    }

    // MARK: Try it

    private var tryItCard: some View {
        LiquidGlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Try it")
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    Spacer()
                    Button(appState.isDictating ? "Stop & insert" : "Test with a button") {
                        onTestVoiceNow()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(!permissions.microphoneGranted || !permissions.speechGranted)
                }

                Text(tryItHint)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                TextEditor(text: $appState.testText)
                    .font(.system(size: 13))
                    .frame(height: 64)
                    .padding(8)
                    .scrollContentBackground(.hidden)
                    .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 12))

                if !appState.lastStatusMessage.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: appState.lastStatusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(appState.lastStatusIsError ? Palette.amber : Palette.mint)
                            .padding(.top, 1)
                        Text(appState.lastStatusMessage)
                            .font(.system(size: 11.5))
                            .foregroundStyle(appState.lastStatusIsError ? Palette.amber : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var tryItHint: String {
        if let toggle = settings.toggleShortcut {
            return "Click in the box, tap \(toggle.shortLabel), say something, then tap it again."
        }
        if let hold = settings.holdShortcut {
            return "Click in the box, hold \(hold.shortLabel), and say something."
        }
        return "Turn on a shortcut above, then try it here."
    }

    // MARK: More options

    private var moreOptionsCard: some View {
        LiquidGlassCard(padding: 0) {
            DisclosureGroup(isExpanded: $showMoreOptions) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Language").font(.system(size: 12.5, weight: .medium))
                            Text("The language you speak in.")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("Language", selection: $settings.localeIdentifier) {
                            ForEach(settings.availableLocales, id: \.id) { locale in
                                Text(locale.name).tag(locale.id)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 190)
                    }

                    optionRow(
                        title: "Add punctuation for me",
                        detail: "Commas, full stops and question marks are added as you speak.",
                        isOn: $settings.autoPunctuation
                    )
                    optionRow(
                        title: "Keep my voice on this Mac",
                        detail: "Recognises speech offline instead of sending it to Apple. Slightly less accurate, and your language may need downloading first.",
                        isOn: $settings.onDeviceOnly
                    )
                    optionRow(
                        title: "Play sounds",
                        detail: "A soft tick when listening starts and a pop when your text lands.",
                        isOn: $settings.soundEffects
                    )
                    optionRow(
                        title: "Give me my clipboard back",
                        detail: "Murmur pastes via the clipboard. This puts back whatever you'd copied before, a moment later.",
                        isOn: $settings.restoreClipboard
                    )
                    optionRow(
                        title: "Show a small bar when idle",
                        detail: "Off keeps Murmur invisible until you dictate. On shows a tiny glass reminder of your shortcut at the bottom of the screen.",
                        isOn: $settings.showIdlePill
                    )
                }
                .padding(.top, 12)
                .padding(.bottom, 4)
            } label: {
                Text("More options")
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(.smooth(duration: 0.3)) { showMoreOptions.toggle() } }
            }
            .padding(16)
        }
    }

    private func optionRow(title: String, detail: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .medium))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}
