import Foundation
import Combine
import Speech

struct DictationHistoryItem: Identifiable, Codable, Equatable {
    let id: UUID
    let text: String
    let date: Date

    init(id: UUID = UUID(), text: String, date: Date = Date()) {
        self.id = id
        self.text = text
        self.date = date
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    // v4 keys: simplest setup by default — just tap Right ⌥. Hold-to-talk is optional and off.
    // Bumping the key means everyone starts from these defaults.
    private enum Keys {
        static let holdShortcut = "murmur.holdShortcut.v4"
        static let toggleShortcut = "murmur.toggleShortcut.v4"
        static let toggleEnabled = "murmur.toggleEnabled.v4"
        static let localeIdentifier = "holdToDictate.localeIdentifier"
        // Renamed: the old key could be stuck on "on-device only", which fails when the offline
        // language model isn't installed — so nothing ever got transcribed.
        static let onDeviceOnly = "murmur.onDeviceOnly.v2"
        static let autoPunctuation = "holdToDictate.autoPunctuation"
        static let soundEffects = "holdToDictate.soundEffects"
        static let restoreClipboard = "holdToDictate.restoreClipboard"
        static let showIdlePill = "murmur.showIdlePill.v2"
        static let holdEnabled = "murmur.holdEnabled.v4"
        static let history = "holdToDictate.history"
        static let hasSeenWelcome = "murmur.hasSeenWelcome"
    }

    nonisolated static let defaultHold: TriggerShortcut = .rightCommand   // used if you switch hold-to-talk on
    nonisolated static let defaultToggle: TriggerShortcut = .rightOption

    @Published private(set) var holdShortcut: TriggerShortcut?
    @Published private(set) var toggleShortcut: TriggerShortcut?

    /// Set the hold key (nil turns hold-to-talk off). If it's the key the tap shortcut uses, the two swap.
    func setHoldShortcut(_ new: TriggerShortcut?) {
        if let new, new == toggleShortcut { toggleShortcut = holdShortcut }
        holdShortcut = new
        persistShortcuts()
    }

    /// Set the tap key (nil turns hands-free mode off). Same swap rule as above.
    func setToggleShortcut(_ new: TriggerShortcut?) {
        if let new, new == holdShortcut { holdShortcut = toggleShortcut }
        toggleShortcut = new
        persistShortcuts()
    }

    var hasSeenWelcome: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.hasSeenWelcome) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.hasSeenWelcome) }
    }

    private func persistShortcuts() {
        if let hold = holdShortcut {
            save(hold, forKey: Keys.holdShortcut)
            UserDefaults.standard.set(true, forKey: Keys.holdEnabled)
        } else {
            UserDefaults.standard.removeObject(forKey: Keys.holdShortcut)
            UserDefaults.standard.set(false, forKey: Keys.holdEnabled)
        }
        if let toggle = toggleShortcut {
            save(toggle, forKey: Keys.toggleShortcut)
            UserDefaults.standard.set(true, forKey: Keys.toggleEnabled)
        } else {
            UserDefaults.standard.removeObject(forKey: Keys.toggleShortcut)
            UserDefaults.standard.set(false, forKey: Keys.toggleEnabled)
        }
    }

    @Published var localeIdentifier: String {
        didSet { UserDefaults.standard.set(localeIdentifier, forKey: Keys.localeIdentifier) }
    }

    @Published var onDeviceOnly: Bool {
        didSet { UserDefaults.standard.set(onDeviceOnly, forKey: Keys.onDeviceOnly) }
    }

    @Published var autoPunctuation: Bool {
        didSet { UserDefaults.standard.set(autoPunctuation, forKey: Keys.autoPunctuation) }
    }

    @Published var soundEffects: Bool {
        didSet { UserDefaults.standard.set(soundEffects, forKey: Keys.soundEffects) }
    }

    @Published var restoreClipboard: Bool {
        didSet { UserDefaults.standard.set(restoreClipboard, forKey: Keys.restoreClipboard) }
    }

    @Published var showIdlePill: Bool {
        didSet { UserDefaults.standard.set(showIdlePill, forKey: Keys.showIdlePill) }
    }

    @Published var history: [DictationHistoryItem] {
        didSet { saveHistory() }
    }

    let availableLocales: [(id: String, name: String)]

    init() {
        let defaults = UserDefaults.standard

        if defaults.bool(forKey: Keys.holdEnabled),
           let data = defaults.data(forKey: Keys.holdShortcut),
           let decoded = try? JSONDecoder().decode(TriggerShortcut.self, from: data) {
            self.holdShortcut = decoded
        } else {
            self.holdShortcut = nil
        }

        let hasTogglePref = defaults.object(forKey: Keys.toggleEnabled) != nil
        if !hasTogglePref {
            self.toggleShortcut = Self.defaultToggle
        } else if defaults.bool(forKey: Keys.toggleEnabled),
                  let data = defaults.data(forKey: Keys.toggleShortcut),
                  let decoded = try? JSONDecoder().decode(TriggerShortcut.self, from: data) {
            self.toggleShortcut = decoded
        } else {
            self.toggleShortcut = nil
        }

        let defaultLocale = Self.bestDefaultLocaleIdentifier()
        self.localeIdentifier = defaults.string(forKey: Keys.localeIdentifier) ?? defaultLocale
        self.onDeviceOnly = defaults.object(forKey: Keys.onDeviceOnly) as? Bool ?? false
        self.autoPunctuation = defaults.object(forKey: Keys.autoPunctuation) as? Bool ?? true
        self.soundEffects = defaults.object(forKey: Keys.soundEffects) as? Bool ?? true
        self.restoreClipboard = defaults.object(forKey: Keys.restoreClipboard) as? Bool ?? true
        self.showIdlePill = defaults.object(forKey: Keys.showIdlePill) as? Bool ?? false

        if let histData = defaults.data(forKey: Keys.history),
           let decoded = try? JSONDecoder().decode([DictationHistoryItem].self, from: histData) {
            self.history = decoded
        } else {
            self.history = []
        }

        let supported = SFSpeechRecognizer.supportedLocales()
        let displayLocale = Locale.current
        self.availableLocales = supported
            .map { locale -> (id: String, name: String) in
                let label = displayLocale.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
                return (id: locale.identifier, name: label)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func addHistory(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        history.insert(DictationHistoryItem(text: trimmed), at: 0)
        if history.count > 10 {
            history = Array(history.prefix(10))
        }
    }

    func clearHistory() {
        history.removeAll()
    }

    private func save(_ shortcut: TriggerShortcut, forKey key: String) {
        if let encoded = try? JSONEncoder().encode(shortcut) {
            UserDefaults.standard.set(encoded, forKey: key)
        }
    }

    private func saveHistory() {
        if let encoded = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(encoded, forKey: Keys.history)
        }
    }

    private static func bestDefaultLocaleIdentifier() -> String {
        let current = Locale.current.identifier
        let supported = SFSpeechRecognizer.supportedLocales()
        if supported.contains(where: { $0.identifier == current }) {
            return current
        }
        if supported.contains(where: { $0.identifier == "en-US" }) {
            return "en-US"
        }
        return supported.first?.identifier ?? "en-US"
    }
}
