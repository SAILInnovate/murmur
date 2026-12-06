import Foundation
import AppKit
import SwiftUI
import Combine

@MainActor
final class AppStatusModel: ObservableObject {
    @Published var isDictating: Bool = false
    @Published var recordingTarget: RecordingTarget? = nil
    @Published var hotkeyActive: Bool = false
    @Published var copiedItemID: UUID? = nil
    @Published var testText: String = ""
    @Published var lastStatusMessage: String = ""
    @Published var lastStatusIsError: Bool = false
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = SettingsStore()
    private let permissions = PermissionManager()
    private let appState = AppStatusModel()
    private let hotkeyMonitor = HotkeyMonitor()
    private let speechEngine = SpeechDictationEngine()
    private let textInserter = TextInserter()
    private let hud = OverlayHUDController()

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var setupWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private var activeSessionKind: ActiveSessionKind = .hold
    private var startedFromTestButton: Bool = false
    private var demoTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupMainMenu()

        setupStatusItem()
        setupPopover()
        bindSettingsAndPermissions()
        setupSpeechCallbacks()
        setupHotkeyMonitor()

        hud.onPillClicked = { [weak self] in
            self?.openSetupWindow()
        }

        permissions.requestAllInitialPermissions()
        refreshIdleHUD()

        AppLog.log("launch: accessibility=\(permissions.accessibilityGranted) mic=\(permissions.microphoneGranted) speech=\(permissions.speechGranted) hold=\(settings.holdShortcut?.shortLabel ?? "off") tap=\(settings.toggleShortcut?.shortLabel ?? "off") eventTap=\(hotkeyMonitor.isUsingCGEventTap)")

        if CommandLine.arguments.contains("--demo-hud") {
            runHUDDemo()
            return
        }

        // Only greet with the window the first time, or while something still needs allowing.
        // (It used to pop up on every launch, which made Murmur feel impossible to put away.)
        if !permissions.allGranted || !settings.hasSeenWelcome {
            settings.hasSeenWelcome = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.openSetupWindow()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSetupWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeyMonitor.stop()
        speechEngine.cancel()
    }

    // MARK: - Menus & windows

    /// Standard menus so ⌘C / ⌘V / ⌘A work in our own test box and ⌘W closes the window.
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Murmur", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            updateStatusIcon(isDictating: false, needsPermissions: !permissions.allGranted)
        }
        statusItem = item
    }

    private func updateStatusIcon(isDictating: Bool, needsPermissions: Bool) {
        guard let button = statusItem?.button else { return }
        let symbolName: String
        if isDictating {
            symbolName = "waveform.circle.fill"
        } else if needsPermissions {
            symbolName = "mic.badge.exclamationmark"
        } else {
            symbolName = "mic.fill"
        }
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Murmur")
        image?.isTemplate = !isDictating
        button.image = image
        button.contentTintColor = isDictating ? .systemRed : nil
    }

    private func setupPopover() {
        let contentView = MenuBarPopoverView(
            settings: settings,
            permissions: permissions,
            appState: appState,
            onOpenSetupWindow: { [weak self] in
                self?.popover?.performClose(nil)
                self?.openSetupWindow()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )

        let pop = NSPopover()
        pop.behavior = .transient
        pop.contentViewController = NSHostingController(rootView: contentView)
        popover = pop
    }

    private func openSetupWindow() {
        permissions.refresh()
        if setupWindow == nil {
            let rootView = SetupWindowView(
                settings: settings,
                permissions: permissions,
                appState: appState,
                onStartRecordingShortcut: { [weak self] target in
                    self?.startRecordingShortcut(for: target)
                },
                onCancelRecordingShortcut: { [weak self] in
                    self?.cancelRecordingShortcut()
                },
                onTestVoiceNow: { [weak self] in
                    guard let self else { return }
                    if self.appState.isDictating {
                        self.finishDictation()
                    } else {
                        self.startedFromTestButton = true
                        self.beginDictation(kind: .toggle, label: "the button")
                    }
                }
            )
            let hosting = NSHostingController(rootView: rootView)
            hosting.sizingOptions = []
            let window = NSWindow(contentViewController: hosting)
            window.title = "Murmur"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            window.setContentSize(NSSize(width: 520, height: 640))
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.center()
            setupWindow = window
        }

        setupWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let popover = popover else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            openPopover()
        }
    }

    private func openPopover() {
        guard let popover = popover, let button = statusItem?.button else { return }
        permissions.refresh()
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    private func refreshIdleHUD() {
        hud.updateIdleAppearance(
            showIdlePill: settings.showIdlePill,
            holdLabel: settings.holdShortcut?.shortLabel,
            toggleLabel: settings.toggleShortcut?.shortLabel
        )
    }

    // MARK: - Bindings

    private func bindSettingsAndPermissions() {
        settings.$holdShortcut
            .sink { [weak self] newShortcut in
                guard let self else { return }
                self.hotkeyMonitor.holdShortcut = newShortcut
                self.refreshIdleHUD()
            }
            .store(in: &cancellables)

        settings.$toggleShortcut
            .sink { [weak self] newShortcut in
                guard let self else { return }
                self.hotkeyMonitor.toggleShortcut = newShortcut
                self.refreshIdleHUD()
            }
            .store(in: &cancellables)

        settings.$showIdlePill
            .dropFirst()
            .sink { [weak self] _ in
                self?.refreshIdleHUD()
            }
            .store(in: &cancellables)

        permissions.$accessibilityGranted
            .combineLatest(permissions.$microphoneGranted, permissions.$speechGranted)
            .sink { [weak self] ax, mic, speech in
                guard let self else { return }
                let allOK = ax && mic && speech
                self.updateStatusIcon(isDictating: self.appState.isDictating, needsPermissions: !allOK)
                if ax && !self.hotkeyMonitor.isUsingCGEventTap {
                    _ = self.hotkeyMonitor.start()
                }
                self.appState.hotkeyActive = self.hotkeyMonitor.isUsingCGEventTap || (ax && self.hotkeyMonitor.isRunning)
                self.refreshIdleHUD()
            }
            .store(in: &cancellables)

        permissions.onAccessibilityGranted = { [weak self] in
            guard let self else { return }
            AppLog.log("permissions: Accessibility granted")
            _ = self.hotkeyMonitor.start()
            self.appState.hotkeyActive = self.hotkeyMonitor.isUsingCGEventTap || self.hotkeyMonitor.isRunning
            self.refreshIdleHUD()
        }
    }

    private func setupHotkeyMonitor() {
        hotkeyMonitor.holdShortcut = settings.holdShortcut
        hotkeyMonitor.toggleShortcut = settings.toggleShortcut

        hotkeyMonitor.onHoldDown = { [weak self] in
            guard let self else { return }
            self.startedFromTestButton = false
            self.beginDictation(kind: .hold, label: self.settings.holdShortcut?.shortLabel ?? "the key")
        }

        hotkeyMonitor.onHoldUp = { [weak self] in
            guard let self else { return }
            if self.appState.isDictating && self.activeSessionKind == .hold {
                self.finishDictation()
            }
        }

        hotkeyMonitor.onToggle = { [weak self] in
            guard let self else { return }
            self.startedFromTestButton = false
            if self.appState.isDictating {
                self.finishDictation()
            } else {
                let label = self.settings.toggleShortcut?.shortLabel ?? "shortcut"
                self.beginDictation(kind: .toggle, label: label)
            }
        }

        hotkeyMonitor.onCancel = { [weak self] in
            self?.cancelDictation()
        }

        hotkeyMonitor.onShortcutRecorded = { [weak self] target, recorded in
            guard let self else { return }
            self.appState.recordingTarget = nil
            guard let shortcut = recorded else { return }
            switch target {
            case .hold:
                self.settings.setHoldShortcut(shortcut)
            case .toggle:
                self.settings.setToggleShortcut(shortcut)
            }
        }

        _ = hotkeyMonitor.start()
        appState.hotkeyActive = hotkeyMonitor.isUsingCGEventTap || (permissions.accessibilityGranted && hotkeyMonitor.isRunning)
    }

    private func setupSpeechCallbacks() {
        speechEngine.onPartialText = { [weak self] partial in
            guard let self, self.appState.isDictating else { return }
            self.hud.updateTranscript(partial)
        }

        speechEngine.onAudioLevel = { [weak self] level in
            guard let self, self.appState.isDictating else { return }
            self.hud.meter.level = level
        }

        speechEngine.onError = { [weak self] message in
            guard let self else { return }
            self.appState.isDictating = false
            self.hotkeyMonitor.isDictating = false
            self.updateStatusIcon(isDictating: false, needsPermissions: !self.permissions.allGranted)
            self.speechEngine.cancel()
            self.appState.lastStatusMessage = "Speech error: \(message)"
            self.appState.lastStatusIsError = true
            self.hud.showToast(message, isError: true, duration: 2.6)
        }
    }

    private func startRecordingShortcut(for target: RecordingTarget) {
        if !hotkeyMonitor.isRunning {
            _ = hotkeyMonitor.start()
        }
        appState.recordingTarget = target
        hotkeyMonitor.beginRecordingShortcut(for: target)
    }

    private func cancelRecordingShortcut() {
        appState.recordingTarget = nil
        hotkeyMonitor.cancelRecordingShortcut()
    }

    // MARK: - Dictation

    private func beginDictation(kind: ActiveSessionKind, label: String) {
        guard !appState.isDictating else { return }

        permissions.refresh()
        guard permissions.microphoneGranted && permissions.speechGranted else {
            AppLog.log("dictation: blocked – mic=\(permissions.microphoneGranted) speech=\(permissions.speechGranted)")
            hud.showToast("Allow Microphone & Speech Recognition first — open Murmur from the menu bar", isError: true, duration: 2.6)
            return
        }

        if popover?.isShown == true {
            popover?.performClose(nil)
        }

        activeSessionKind = kind

        do {
            try speechEngine.start(
                localeIdentifier: settings.localeIdentifier,
                onDeviceOnly: settings.onDeviceOnly,
                autoPunctuation: settings.autoPunctuation
            )
            AppLog.log("dictation: begin kind=\(kind)")
            appState.isDictating = true
            hotkeyMonitor.isDictating = true
            updateStatusIcon(isDictating: true, needsPermissions: false)
            playCueSound(start: true)
            hud.showListening(kind: kind, shortcutLabel: label)
        } catch {
            AppLog.log("dictation: failed to start – \(error.localizedDescription)")
            appState.lastStatusMessage = error.localizedDescription
            appState.lastStatusIsError = true
            hud.showToast(error.localizedDescription, isError: true, duration: 2.6)
        }
    }

    private func finishDictation() {
        guard appState.isDictating else { return }

        appState.isDictating = false
        hotkeyMonitor.isDictating = false
        updateStatusIcon(isDictating: false, needsPermissions: !permissions.allGranted)
        hud.showFinishing()

        let wasTestButton = startedFromTestButton
        startedFromTestButton = false

        speechEngine.stopAndFinalize { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch result {
                case .success(let text):
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty {
                        self.appState.lastStatusMessage = "No speech detected — check your microphone input."
                        self.appState.lastStatusIsError = true
                        self.hud.showToast("Didn't catch that", isError: true, duration: 1.3)
                        return
                    }

                    self.settings.addHistory(trimmed)
                    self.playCueSound(start: false)

                    // The "Test with a button" click moved focus off the test box, so drop the text straight in.
                    if wasTestButton && NSApp.isActive {
                        if self.appState.testText.isEmpty {
                            self.appState.testText = trimmed
                        } else {
                            self.appState.testText += " " + trimmed
                        }
                        self.appState.lastStatusMessage = "Heard: “\(trimmed)”"
                        self.appState.lastStatusIsError = false
                        self.hud.showToast("Inserted", isError: false, duration: 1.0)
                        return
                    }

                    self.textInserter.insertText(trimmed, restoreClipboard: self.settings.restoreClipboard) { [weak self] insertResult in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            switch insertResult {
                            case .inserted(let appName):
                                self.appState.lastStatusMessage = "Typed into \(appName): “\(trimmed)”"
                                self.appState.lastStatusIsError = false
                                self.hud.showToast("Inserted", isError: false, duration: 1.0)
                            case .copiedOnlyNeedsAccessibility:
                                self.appState.lastStatusMessage = "Copied to your clipboard — turn on Accessibility for Murmur so it can type for you."
                                self.appState.lastStatusIsError = true
                                self.hud.showToast("Copied — turn on Accessibility so Murmur can type for you", isError: true, duration: 3.2)
                            case .empty:
                                self.hud.restoreRestingState()
                            }
                        }
                    }

                case .failure(let error):
                    self.appState.lastStatusMessage = error.localizedDescription
                    self.appState.lastStatusIsError = true
                    self.hud.showToast(error.localizedDescription, isError: true, duration: 2.4)
                }
            }
        }
    }

    private func cancelDictation() {
        guard appState.isDictating else { return }
        AppLog.log("dictation: cancelled")
        appState.isDictating = false
        hotkeyMonitor.isDictating = false
        speechEngine.cancel()
        updateStatusIcon(isDictating: false, needsPermissions: !permissions.allGranted)
        hud.showToast("Cancelled", isError: false, duration: 0.8)
    }

    private func playCueSound(start: Bool) {
        guard settings.soundEffects else { return }
        let soundName = NSSound.Name(start ? "Tink" : "Pop")
        if let sound = NSSound(named: soundName) {
            sound.volume = 0.25
            sound.play()
        }
    }

    // MARK: - Visual demo (launch with --demo-hud to preview the bar without a microphone)

    private func runHUDDemo() {
        let script: [(delay: TimeInterval, action: () -> Void)] = [
            (0.8, { [weak self] in self?.hud.showListening(kind: .hold, shortcutLabel: "Right ⌘") }),
            (2.4, { [weak self] in self?.hud.updateTranscript("Hey, can you send me the notes from") }),
            (3.6, { [weak self] in self?.hud.updateTranscript("Hey, can you send me the notes from yesterday's meeting when you get a chance?") }),
            (5.6, { [weak self] in self?.hud.showFinishing() }),
            (6.8, { [weak self] in self?.hud.showToast("Inserted", isError: false, duration: 1.2) }),
            (9.4, { [weak self] in self?.hud.showListening(kind: .toggle, shortcutLabel: "Right ⌥") }),
            (11.4, { [weak self] in self?.hud.showToast("Copied — turn on Accessibility so Murmur can type for you", isError: true, duration: 2.0) }),
        ]
        let loop: TimeInterval = 14.5

        func run() {
            for step in script {
                DispatchQueue.main.asyncAfter(deadline: .now() + step.delay) { step.action() }
            }
        }
        run()
        demoTimer = Timer.scheduledTimer(withTimeInterval: loop, repeats: true) { _ in
            MainActor.assumeIsolated { run() }
        }

        // Fake speech energy so the orb and waveform move.
        var tick = 0.0
        Timer.scheduledTimer(withTimeInterval: 1.0 / 40.0, repeats: true) { [weak self] _ in
            tick += 1.0 / 40.0
            let envelope = (sin(tick * 1.3) + 1) / 2
            let syllables = (sin(tick * 9.0) + 1) / 2
            Task { @MainActor [weak self] in
                self?.hud.meter.level = Float(0.15 + 0.8 * envelope * syllables)
            }
        }
    }
}
