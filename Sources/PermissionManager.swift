import Foundation
import AVFoundation
import Speech
import ApplicationServices
import AppKit

@MainActor
final class PermissionManager: ObservableObject {
    @Published var microphoneGranted: Bool = false
    @Published var speechGranted: Bool = false
    @Published var accessibilityGranted: Bool = false

    var allGranted: Bool {
        microphoneGranted && speechGranted && accessibilityGranted
    }

    var onAccessibilityGranted: (() -> Void)?

    private var pollTimer: Timer?

    init() {
        refresh()
        startPollingIfNeeded()
    }

    func refresh() {
        let prevAccessibility = accessibilityGranted

        microphoneGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        speechGranted = SFSpeechRecognizer.authorizationStatus() == .authorized
        accessibilityGranted = AXIsProcessTrusted()

        if !prevAccessibility && accessibilityGranted {
            onAccessibilityGranted?()
        }

        if allGranted {
            stopPolling()
        } else {
            startPollingIfNeeded()
        }
    }

    func requestMicrophone() {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                Task { @MainActor in
                    self?.refresh()
                }
            }
        case .denied, .restricted:
            openSystemSettings(anchor: "Privacy_Microphone")
        case .authorized:
            refresh()
        @unknown default:
            refresh()
        }
    }

    func requestSpeechRecognition() {
        let status = SFSpeechRecognizer.authorizationStatus()
        switch status {
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { [weak self] _ in
                Task { @MainActor in
                    self?.refresh()
                }
            }
        case .denied, .restricted:
            openSystemSettings(anchor: "Privacy_SpeechRecognition")
        case .authorized:
            refresh()
        @unknown default:
            refresh()
        }
    }

    func requestAccessibility() {
        let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options)
        openSystemSettings(anchor: "Privacy_Accessibility")
        startPollingIfNeeded()
    }

    func requestAllInitialPermissions() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
        }
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            SFSpeechRecognizer.requestAuthorization { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
        }
        if !AXIsProcessTrusted() {
            let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
            _ = AXIsProcessTrustedWithOptions(options)
        }
        refresh()
    }

    func openSystemSettings(anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func startPollingIfNeeded() {
        guard pollTimer == nil else { return }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }
}
