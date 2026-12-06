import SwiftUI
import AppKit

/// The small panel under the menu-bar icon. Deliberately minimal: status, how to dictate, recent text.
struct MenuBarPopoverView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var permissions: PermissionManager
    @ObservedObject var appState: AppStatusModel

    let onOpenSetupWindow: () -> Void
    let onQuit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if !permissions.allGranted {
                Button(action: onOpenSetupWindow) {
                    Label("Allow permissions", systemImage: "arrow.right.circle.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
            }

            VStack(alignment: .leading, spacing: 10) {
                if let toggle = settings.toggleShortcut {
                    shortcutLine(
                        key: toggle.shortLabel,
                        accent: Palette.violet,
                        title: "Tap to start, tap to finish",
                        detail: "Your words are typed where your cursor is"
                    )
                }
                if let hold = settings.holdShortcut {
                    shortcutLine(
                        key: hold.shortLabel,
                        accent: Palette.cyan,
                        title: "Hold to talk",
                        detail: "Release to insert"
                    )
                }
            }

            if !settings.history.isEmpty {
                historySection
            }

            HStack {
                Button("Settings…", action: onOpenSetupWindow)
                    .buttonStyle(.glass)
                    .controlSize(.small)
                Spacer()
                Button("Quit", action: onQuit)
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
        }
        .padding(16)
        .frame(width: 330)
    }

    private var header: some View {
        HStack(spacing: 11) {
            MurmurEmblem(size: 36, isActive: appState.isDictating, needsSetup: !permissions.allGranted)
            VStack(alignment: .leading, spacing: 1) {
                Text("Murmur")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                Text(statusSubtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var statusSubtitle: String {
        if appState.isDictating { return "Listening…" }
        if !permissions.allGranted { return "Needs a couple of permissions" }
        return "Ready in every app"
    }

    private func shortcutLine(key: String, accent: Color, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            KeyCap(label: key, accent: accent, size: 12.5)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Recent — tap to copy")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear") { settings.clearHistory() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            ForEach(settings.history.prefix(3)) { item in
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.text, forType: .string)
                    appState.copiedItemID = item.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        if appState.copiedItemID == item.id { appState.copiedItemID = nil }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(item.text)
                            .font(.system(size: 12))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .foregroundStyle(.primary)
                        Spacer(minLength: 4)
                        Image(systemName: appState.copiedItemID == item.id ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5))
                            .foregroundStyle(appState.copiedItemID == item.id ? Palette.mint : Color.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
    }
}
