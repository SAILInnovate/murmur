import Foundation
import CoreGraphics
import Carbon.HIToolbox
import AppKit

enum RecordingTarget: Equatable {
    case hold
    case toggle
}

/// Watches the keyboard globally for two independent shortcuts:
///  • HOLD   – press & hold to talk, release to insert.
///  • TOGGLE – quick tap to start, quick tap again to insert.
final class HotkeyMonitor {
    var holdShortcut: TriggerShortcut? = nil
    var toggleShortcut: TriggerShortcut? = SettingsStore.defaultToggle
    var isDictating: Bool = false

    var onHoldDown: (() -> Void)?
    var onHoldUp: (() -> Void)?
    var onToggle: (() -> Void)?
    var onCancel: (() -> Void)?
    var onShortcutRecorded: ((RecordingTarget, TriggerShortcut?) -> Void)?

    private(set) var isRunning: Bool = false
    private(set) var isUsingCGEventTap: Bool = false

    /// Events we post ourselves (the ⌘V paste) carry this marker so we never react to them.
    static let syntheticEventMarker: Int64 = 0x4D55524D  // "MURM"

    /// A lone modifier must be held this long (and alone) before dictation starts.
    private static let holdActivationDelay: TimeInterval = 0.12
    /// A "tap" is a press shorter than this with nothing else touched.
    private static let maxTapDuration: TimeInterval = 0.45

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var globalNSEventMonitor: Any?
    private var localNSEventMonitor: Any?

    // Hold tracking
    private enum HoldState { case idle, pending, active }
    private var holdState: HoldState = .idle
    private var holdPendingWork: DispatchWorkItem?
    private var holdActivatedAt: Date = .distantPast
    private var holdWatchdog: Timer?

    private var isHoldActive: Bool { holdState == .active }

    // Toggle tracking
    private var isToggleArmed: Bool = false
    private var toggleArmedAt: Date = .distantPast
    private var toggleCancelledByOtherKey: Bool = false

    // Custom shortcut recording
    private var recordingTarget: RecordingTarget? = nil
    private var peakRecordedMods: CGEventFlags = []
    private var peakRecordedModCount: Int = 0
    private var singleRecordedModKeyCode: UInt16? = nil

    @discardableResult
    func start() -> Bool {
        if isUsingCGEventTap { return true }

        if startCGEventTap() {
            stopFallbackMonitors()
            isRunning = true
            isUsingCGEventTap = true
            AppLog.log("hotkeys: event tap running")
            return true
        }

        startFallbackMonitors()
        isRunning = (globalNSEventMonitor != nil || localNSEventMonitor != nil)
        isUsingCGEventTap = false
        AppLog.log("hotkeys: event tap FAILED (Accessibility not granted?) – fallback monitors running=\(isRunning)")
        return isRunning
    }

    func stop() {
        stopCGEventTap()
        stopFallbackMonitors()
        resetTracking()
        isRunning = false
        isUsingCGEventTap = false
    }

    func beginRecordingShortcut(for target: RecordingTarget) {
        resetTracking()
        recordingTarget = target
        peakRecordedMods = []
        peakRecordedModCount = 0
        singleRecordedModKeyCode = nil
    }

    func cancelRecordingShortcut() {
        recordingTarget = nil
        peakRecordedMods = []
        peakRecordedModCount = 0
        singleRecordedModKeyCode = nil
    }

    deinit {
        stop()
    }

    private func resetTracking() {
        holdPendingWork?.cancel()
        holdPendingWork = nil
        holdWatchdog?.invalidate()
        holdWatchdog = nil
        holdState = .idle
        isToggleArmed = false
    }

    // MARK: - Event sources

    private func startCGEventTap() -> Bool {
        var mask: CGEventMask = 0
        for type in [CGEventType.flagsChanged, .keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .otherMouseDown] {
            mask |= (1 << type.rawValue)
        }

        let userInfo = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon = refcon else {
                    return Unmanaged.passUnretained(event)
                }
                let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
                return monitor.handleCGEvent(type: type, event: event)
            },
            userInfo: userInfo
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        return true
    }

    private func stopCGEventTap() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        runLoopSource = nil
        eventTap = nil
    }

    private func startFallbackMonitors() {
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        if globalNSEventMonitor == nil {
            globalNSEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
                self?.handleNSEvent(event)
            }
        }
        if localNSEventMonitor == nil {
            localNSEventMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                let consumed = self?.handleNSEvent(event) ?? false
                return consumed ? nil : event
            }
        }
    }

    private func stopFallbackMonitors() {
        if let m = globalNSEventMonitor {
            NSEvent.removeMonitor(m)
            globalNSEventMonitor = nil
        }
        if let m = localNSEventMonitor {
            NSEvent.removeMonitor(m)
            localNSEventMonitor = nil
        }
    }

    @discardableResult
    private func handleNSEvent(_ event: NSEvent) -> Bool {
        // NSEvent and CGEvent share the same modifier bit layout (including per-key device bits).
        let flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
        switch event.type {
        case .flagsChanged:
            return processEvent(kind: .flagsChanged, keyCode: event.keyCode, flags: flags, isRepeat: false)
        case .keyDown:
            return processEvent(kind: .keyDown, keyCode: event.keyCode, flags: flags, isRepeat: event.isARepeat)
        case .keyUp:
            return processEvent(kind: .keyUp, keyCode: event.keyCode, flags: flags, isRepeat: false)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            return processEvent(kind: .mouseDown, keyCode: 0, flags: flags, isRepeat: false)
        default:
            return false
        }
    }

    private func handleCGEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            AppLog.log("hotkeys: tap was disabled by macOS (\(type.rawValue)) – re-enabling")
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            // We may have missed a key-up while disabled; don't leave dictation stuck.
            if holdState == .active { endHold(reason: "tap re-enabled") } else { resetTracking() }
            return Unmanaged.passUnretained(event)
        }

        // Ignore keys we generated ourselves (the paste).
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticEventMarker {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let isRepeat = (type == .keyDown) && (event.getIntegerValueField(.keyboardEventAutorepeat) != 0)

        let kind: EventKind
        switch type {
        case .flagsChanged: kind = .flagsChanged
        case .keyDown: kind = .keyDown
        case .keyUp: kind = .keyUp
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: kind = .mouseDown
        default: return Unmanaged.passUnretained(event)
        }

        let shouldSwallow = processEvent(kind: kind, keyCode: keyCode, flags: event.flags, isRepeat: isRepeat)
        return shouldSwallow ? nil : Unmanaged.passUnretained(event)
    }

    private enum EventKind {
        case flagsChanged
        case keyDown
        case keyUp
        case mouseDown
    }

    // MARK: - Dispatch

    private func processEvent(
        kind: EventKind,
        keyCode: UInt16,
        flags: CGEventFlags,
        isRepeat: Bool
    ) -> Bool {
        if let target = recordingTarget {
            return handleRecording(target: target, kind: kind, keyCode: keyCode, flags: flags, isRepeat: isRepeat)
        }

        // Esc cancels an in-progress dictation without inserting anything.
        if isDictating && kind == .keyDown && keyCode == UInt16(kVK_Escape) {
            AppLog.log("hotkeys: Esc → cancel")
            resetTracking()
            DispatchQueue.main.async { [weak self] in self?.onCancel?() }
            return true
        }

        if let hold = holdShortcut,
           processHoldShortcut(hold, kind: kind, keyCode: keyCode, flags: flags, isRepeat: isRepeat) {
            return true
        }

        if let toggle = toggleShortcut, holdState != .active {
            if processToggleShortcut(toggle, kind: kind, keyCode: keyCode, flags: flags, isRepeat: isRepeat) {
                return true
            }
        }

        return false
    }

    // MARK: - Recording a custom shortcut

    private func handleRecording(
        target: RecordingTarget,
        kind: EventKind,
        keyCode: UInt16,
        flags: CGEventFlags,
        isRepeat: Bool
    ) -> Bool {
        switch kind {
        case .flagsChanged:
            let currentMods = flags.intersection(TriggerShortcut.allModifierMask)
            let count = TriggerShortcut.countModifiers(currentMods)

            if count > peakRecordedModCount {
                peakRecordedMods = currentMods
                peakRecordedModCount = count
                if count == 1 {
                    singleRecordedModKeyCode = keyCode
                }
            }

            if currentMods.isEmpty && peakRecordedModCount > 0 {
                let captured: TriggerShortcut?
                if peakRecordedModCount >= 2 {
                    captured = .modifierChord(flagsRawValue: peakRecordedMods.rawValue)
                } else if let singleKC = singleRecordedModKeyCode {
                    captured = .singleModifier(keyCode: singleKC, flagRawValue: peakRecordedMods.rawValue)
                } else {
                    captured = nil
                }

                cancelRecordingShortcut()
                DispatchQueue.main.async { [weak self] in
                    self?.onShortcutRecorded?(target, captured)
                }
            }
            return false

        case .keyDown:
            if isRepeat { return true }
            let mods = flags.intersection(TriggerShortcut.allModifierMask)
            cancelRecordingShortcut()

            if keyCode == UInt16(kVK_Escape) && mods.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    self?.onShortcutRecorded?(target, nil)
                }
                return true
            }

            let captured = TriggerShortcut.keyCombo(
                keyCode: keyCode,
                modifiersRawValue: mods.rawValue
            )
            DispatchQueue.main.async { [weak self] in
                self?.onShortcutRecorded?(target, captured)
            }
            return true

        case .keyUp, .mouseDown:
            return false
        }
    }

    // MARK: - Hold shortcut

    private func beginHoldPending() {
        guard holdState == .idle, !isDictating else { return }
        holdState = .pending
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.holdState == .pending else { return }
            self.activateHold()
        }
        holdPendingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.holdActivationDelay, execute: work)
    }

    private func cancelHoldPending() {
        guard holdState == .pending else { return }
        holdPendingWork?.cancel()
        holdPendingWork = nil
        holdState = .idle
    }

    private func activateHold() {
        holdPendingWork = nil
        holdState = .active
        holdActivatedAt = Date()
        AppLog.log("hotkeys: HOLD down")
        startHoldWatchdog()
        onHoldDown?()
    }

    private func endHold(reason: String) {
        guard holdState == .active else { return }
        holdState = .idle
        holdWatchdog?.invalidate()
        holdWatchdog = nil
        AppLog.log("hotkeys: HOLD up (\(reason))")
        DispatchQueue.main.async { [weak self] in self?.onHoldUp?() }
    }

    private func cancelActiveHold(reason: String) {
        guard holdState == .active else { return }
        holdState = .idle
        holdWatchdog?.invalidate()
        holdWatchdog = nil
        AppLog.log("hotkeys: HOLD cancelled (\(reason))")
        DispatchQueue.main.async { [weak self] in self?.onCancel?() }
    }

    /// Safety net: if macOS ever drops the key-up event, notice that the key is physically up and finish,
    /// so the "Listening" bar can never get stuck on screen.
    private func startHoldWatchdog() {
        holdWatchdog?.invalidate()
        holdWatchdog = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            guard let self, self.holdState == .active else { return }
            if !self.isHoldKeyPhysicallyDown() {
                self.endHold(reason: "watchdog: key already released")
            }
        }
    }

    private func isHoldKeyPhysicallyDown() -> Bool {
        guard let hold = holdShortcut else { return false }
        switch hold {
        case .singleModifier(let keyCode, _):
            return CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(keyCode))
        case .keyCombo(let keyCode, _):
            return CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(keyCode))
        case .modifierChord(let raw):
            let chord = CGEventFlags(rawValue: raw)
            return CGEventSource.flagsState(.combinedSessionState).contains(chord)
        }
    }

    private func processHoldShortcut(
        _ shortcut: TriggerShortcut,
        kind: EventKind,
        keyCode: UInt16,
        flags: CGEventFlags,
        isRepeat: Bool
    ) -> Bool {
        switch shortcut {
        case .singleModifier(let targetKeyCode, let flagRawValue):
            let targetFlag = CGEventFlags(rawValue: flagRawValue)
            switch kind {
            case .flagsChanged:
                let others = flags.intersection(TriggerShortcut.allModifierMask).subtracting(targetFlag)
                if keyCode == targetKeyCode {
                    if TriggerShortcut.isModifierDown(keyCode: keyCode, flags: flags, family: targetFlag) {
                        if others.isEmpty { beginHoldPending() } else { cancelHoldPending() }
                    } else {
                        if holdState == .pending {
                            cancelHoldPending()          // just a tap of this key – not a hold
                        } else {
                            endHold(reason: "key released")
                        }
                    }
                } else if !others.isEmpty {
                    cancelHoldPending()                  // another modifier joined: it's a chord, not a hold
                }
            case .keyDown:
                if holdState == .pending {
                    cancelHoldPending()                  // e.g. ⌘C – a real shortcut, stay out of the way
                } else if holdState == .active && Date().timeIntervalSince(holdActivatedAt) < 0.25 {
                    cancelActiveHold(reason: "another key pressed right after")
                }
            case .mouseDown:
                cancelHoldPending()
            case .keyUp:
                break
            }
            return false

        case .modifierChord(let flagsRawValue):
            let chord = CGEventFlags(rawValue: flagsRawValue)
            switch kind {
            case .flagsChanged:
                let currentMods = flags.intersection(TriggerShortcut.allModifierMask)
                if holdState == .idle && !isDictating && currentMods == chord {
                    holdState = .active
                    holdActivatedAt = Date()
                    AppLog.log("hotkeys: HOLD down (chord)")
                    startHoldWatchdog()
                    onHoldDown?()
                } else if holdState == .active && !currentMods.contains(chord) {
                    endHold(reason: "chord released")
                }
            case .keyDown:
                if holdState == .active && Date().timeIntervalSince(holdActivatedAt) < 0.35 {
                    cancelActiveHold(reason: "another key pressed right after")
                }
            default:
                break
            }
            return false

        case .keyCombo(let targetKeyCode, let requiredModsRaw):
            let requiredMods = CGEventFlags(rawValue: requiredModsRaw)
            let mask: CGEventFlags = requiredMods.contains(.maskSecondaryFn)
                ? TriggerShortcut.allModifierMask
                : TriggerShortcut.standardModifierMask
            let currentMods = flags.intersection(mask)

            switch kind {
            case .keyDown:
                if keyCode == targetKeyCode && currentMods == requiredMods {
                    if isRepeat { return true }
                    if holdState == .idle && !isDictating {
                        holdState = .active
                        holdActivatedAt = Date()
                        AppLog.log("hotkeys: HOLD down (key combo)")
                        startHoldWatchdog()
                        onHoldDown?()
                    }
                    return true
                }
            case .keyUp:
                if keyCode == targetKeyCode && holdState == .active {
                    endHold(reason: "key released")
                    return true
                }
            case .flagsChanged:
                if holdState == .active && !requiredMods.isEmpty && !currentMods.contains(requiredMods) {
                    endHold(reason: "modifier released")
                }
            case .mouseDown:
                break
            }
            return false
        }
    }

    // MARK: - Toggle shortcut

    private func fireToggle() {
        AppLog.log("hotkeys: TOGGLE")
        DispatchQueue.main.async { [weak self] in self?.onToggle?() }
    }

    private func processToggleShortcut(
        _ shortcut: TriggerShortcut,
        kind: EventKind,
        keyCode: UInt16,
        flags: CGEventFlags,
        isRepeat: Bool
    ) -> Bool {
        switch shortcut {
        case .singleModifier(let targetKeyCode, let flagRawValue):
            let targetFlag = CGEventFlags(rawValue: flagRawValue)
            switch kind {
            case .flagsChanged:
                let others = flags.intersection(TriggerShortcut.allModifierMask).subtracting(targetFlag)
                if keyCode == targetKeyCode {
                    if TriggerShortcut.isModifierDown(keyCode: keyCode, flags: flags, family: targetFlag) {
                        if others.isEmpty && !isToggleArmed {
                            isToggleArmed = true
                            toggleArmedAt = Date()
                            toggleCancelledByOtherKey = false
                        }
                    } else if isToggleArmed {
                        isToggleArmed = false
                        let wasQuick = Date().timeIntervalSince(toggleArmedAt) <= Self.maxTapDuration
                        if !toggleCancelledByOtherKey && wasQuick { fireToggle() }
                    }
                } else if isToggleArmed && !others.isEmpty {
                    toggleCancelledByOtherKey = true
                }
            case .keyDown, .mouseDown:
                if isToggleArmed { toggleCancelledByOtherKey = true }
            case .keyUp:
                break
            }
            return false

        case .modifierChord(let flagsRawValue):
            let chord = CGEventFlags(rawValue: flagsRawValue)
            switch kind {
            case .flagsChanged:
                let currentMods = flags.intersection(TriggerShortcut.allModifierMask)
                if currentMods == chord {
                    if !isToggleArmed {
                        isToggleArmed = true
                        toggleArmedAt = Date()
                        toggleCancelledByOtherKey = false
                    }
                } else if isToggleArmed && currentMods.isEmpty {
                    isToggleArmed = false
                    let wasQuick = Date().timeIntervalSince(toggleArmedAt) <= Self.maxTapDuration
                    if !toggleCancelledByOtherKey && wasQuick { fireToggle() }
                } else if isToggleArmed && !chord.contains(currentMods) {
                    toggleCancelledByOtherKey = true
                }
            case .keyDown, .mouseDown:
                if isToggleArmed { toggleCancelledByOtherKey = true }
            case .keyUp:
                break
            }
            return false

        case .keyCombo(let targetKeyCode, let requiredModsRaw):
            let requiredMods = CGEventFlags(rawValue: requiredModsRaw)
            let mask: CGEventFlags = requiredMods.contains(.maskSecondaryFn)
                ? TriggerShortcut.allModifierMask
                : TriggerShortcut.standardModifierMask
            let currentMods = flags.intersection(mask)

            if kind == .keyDown && keyCode == targetKeyCode && currentMods == requiredMods {
                if isRepeat { return true }
                fireToggle()
                return true
            }
            return false
        }
    }
}
