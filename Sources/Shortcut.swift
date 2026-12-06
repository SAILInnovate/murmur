import Foundation
import Carbon.HIToolbox
import CoreGraphics

enum ActiveSessionKind: Equatable {
    case hold
    case toggle
}

enum TriggerShortcut: Codable, Equatable, Hashable {
    /// A single specific modifier key held by itself (e.g. Right Option, Fn/Globe, Right Command).
    case singleModifier(keyCode: UInt16, flagRawValue: UInt64)
    /// Two or more modifier keys held together (e.g. ⌃ + ⌥, ⌘ + ⌥, Fn + ⌥).
    case modifierChord(flagsRawValue: UInt64)
    /// A regular key, optionally combined with modifier flags (e.g. F5, ⌥ + Space).
    case keyCombo(keyCode: UInt16, modifiersRawValue: UInt64)

    static let controlOption = TriggerShortcut.modifierChord(
        flagsRawValue: CGEventFlags([.maskControl, .maskAlternate]).rawValue
    )
    static let commandOption = TriggerShortcut.modifierChord(
        flagsRawValue: CGEventFlags([.maskCommand, .maskAlternate]).rawValue
    )
    static let optionShift = TriggerShortcut.modifierChord(
        flagsRawValue: CGEventFlags([.maskAlternate, .maskShift]).rawValue
    )
    static let rightOption = TriggerShortcut.singleModifier(
        keyCode: UInt16(kVK_RightOption),
        flagRawValue: CGEventFlags.maskAlternate.rawValue
    )
    static let fnGlobe = TriggerShortcut.singleModifier(
        keyCode: UInt16(kVK_Function),
        flagRawValue: CGEventFlags.maskSecondaryFn.rawValue
    )
    static let rightCommand = TriggerShortcut.singleModifier(
        keyCode: UInt16(kVK_RightCommand),
        flagRawValue: CGEventFlags.maskCommand.rawValue
    )
    static let f5 = TriggerShortcut.keyCombo(
        keyCode: UInt16(kVK_F5),
        modifiersRawValue: 0
    )
    static let optionSpace = TriggerShortcut.keyCombo(
        keyCode: UInt16(kVK_Space),
        modifiersRawValue: CGEventFlags.maskAlternate.rawValue
    )

    struct Preset: Identifiable {
        let name: String
        let shortcut: TriggerShortcut
        let detail: String
        var id: TriggerShortcut { shortcut }
    }

    /// Suggestions shown under "Change" — each one says what it is and why you might pick it.
    static let presets: [Preset] = [
        Preset(name: "Right ⌘", shortcut: .rightCommand,
               detail: "Right-hand thumb key. Your normal ⌘ shortcuts still work — Murmur only starts if you hold it on its own."),
        Preset(name: "Right ⌥", shortcut: .rightOption,
               detail: "Rarely used by other apps, so it's very unlikely to get in your way."),
        Preset(name: "Fn / 🌐", shortcut: .fnGlobe,
               detail: "The bottom-left key. If an emoji picker pops up, switch that off in System Settings → Keyboard."),
        Preset(name: "⌃ + ⌥", shortcut: .controlOption,
               detail: "Two keys at once, so it can never fire by accident."),
        Preset(name: "F5", shortcut: .f5,
               detail: "A single function key."),
    ]

    // MARK: Modifier key helpers

    /// Hardware-level "this exact key is down" bits (left and right keys are separate).
    private static let deviceMasks: [UInt16: UInt64] = [
        UInt16(kVK_Control): 0x0000_0001,
        UInt16(kVK_Shift): 0x0000_0002,
        UInt16(kVK_RightShift): 0x0000_0004,
        UInt16(kVK_Command): 0x0000_0008,
        UInt16(kVK_RightCommand): 0x0000_0010,
        UInt16(kVK_Option): 0x0000_0020,
        UInt16(kVK_RightOption): 0x0000_0040,
        UInt16(kVK_RightControl): 0x0000_2000,
    ]

    /// True when the specific physical modifier key `keyCode` is pressed — so holding LEFT ⌘
    /// never gets confused with RIGHT ⌘.
    static func isModifierDown(keyCode: UInt16, flags: CGEventFlags, family: CGEventFlags) -> Bool {
        guard flags.contains(family) else { return false }
        guard let mask = deviceMasks[keyCode] else { return true }
        let anyDeviceBit = deviceMasks.values.reduce(0, |)
        if flags.rawValue & anyDeviceBit == 0 { return true }   // no per-key info available
        return flags.rawValue & mask != 0
    }

    static let standardModifierMask: CGEventFlags = [
        .maskCommand, .maskAlternate, .maskControl, .maskShift
    ]

    static let allModifierMask: CGEventFlags = [
        .maskCommand, .maskAlternate, .maskControl, .maskShift, .maskSecondaryFn
    ]

    static func countModifiers(_ flags: CGEventFlags) -> Int {
        var count = 0
        if flags.contains(.maskControl) { count += 1 }
        if flags.contains(.maskAlternate) { count += 1 }
        if flags.contains(.maskShift) { count += 1 }
        if flags.contains(.maskCommand) { count += 1 }
        if flags.contains(.maskSecondaryFn) { count += 1 }
        return count
    }

    static func modifierFlag(for keyCode: UInt16) -> CGEventFlags? {
        switch Int(keyCode) {
        case kVK_Option, kVK_RightOption: return .maskAlternate
        case kVK_Command, kVK_RightCommand: return .maskCommand
        case kVK_Control, kVK_RightControl: return .maskControl
        case kVK_Shift, kVK_RightShift: return .maskShift
        case kVK_Function: return .maskSecondaryFn
        default: return nil
        }
    }

    var displayName: String {
        switch self {
        case .singleModifier(let keyCode, _):
            return KeyCodeNames.modifierName(for: keyCode)
        case .modifierChord(let flagsRawValue):
            return Self.modifierSymbols(for: CGEventFlags(rawValue: flagsRawValue)).joined(separator: " + ")
        case .keyCombo(let keyCode, let modifiersRawValue):
            var parts = Self.modifierSymbols(for: CGEventFlags(rawValue: modifiersRawValue))
            parts.append(KeyCodeNames.keyName(for: keyCode))
            return parts.joined(separator: " + ")
        }
    }

    /// True for a lone modifier key (⌘ ⌥ ⌃ ⇧ Fn) — these get a tiny "are you really holding it?" delay
    /// so everyday shortcuts like ⌘C never flash the dictation bar.
    var isSingleModifier: Bool {
        if case .singleModifier = self { return true }
        return false
    }

    var shortLabel: String {
        switch self {
        case .singleModifier(let keyCode, _):
            switch Int(keyCode) {
            case kVK_RightOption: return "Right ⌥"
            case kVK_Option: return "Left ⌥"
            case kVK_RightCommand: return "Right ⌘"
            case kVK_Command: return "Left ⌘"
            case kVK_RightControl: return "Right ⌃"
            case kVK_Control: return "Left ⌃"
            case kVK_RightShift: return "Right ⇧"
            case kVK_Shift: return "Left ⇧"
            case kVK_Function: return "Fn"
            default: return displayName
            }
        case .modifierChord(let flagsRawValue):
            return Self.modifierSymbols(for: CGEventFlags(rawValue: flagsRawValue)).joined(separator: " + ")
        case .keyCombo(let keyCode, let modifiersRawValue):
            var parts = Self.modifierSymbols(for: CGEventFlags(rawValue: modifiersRawValue))
            parts.append(KeyCodeNames.keyName(for: keyCode))
            return parts.joined(separator: " + ")
        }
    }

    private static func modifierSymbols(for flags: CGEventFlags) -> [String] {
        var parts: [String] = []
        if flags.contains(.maskSecondaryFn) { parts.append("Fn") }
        if flags.contains(.maskControl) { parts.append("⌃") }
        if flags.contains(.maskAlternate) { parts.append("⌥") }
        if flags.contains(.maskShift) { parts.append("⇧") }
        if flags.contains(.maskCommand) { parts.append("⌘") }
        return parts
    }
}

enum KeyCodeNames {
    static func modifierName(for keyCode: UInt16) -> String {
        switch Int(keyCode) {
        case kVK_RightOption: return "Right Option (⌥)"
        case kVK_Option: return "Left Option (⌥)"
        case kVK_RightCommand: return "Right Command (⌘)"
        case kVK_Command: return "Left Command (⌘)"
        case kVK_RightControl: return "Right Control (⌃)"
        case kVK_Control: return "Left Control (⌃)"
        case kVK_RightShift: return "Right Shift (⇧)"
        case kVK_Shift: return "Left Shift (⇧)"
        case kVK_Function: return "Fn / Globe (🌐)"
        default: return "Modifier (\(keyCode))"
        }
    }

    static func keyName(for keyCode: UInt16) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return "Space"
        case kVK_Return: return "Return"
        case kVK_Tab: return "Tab"
        case kVK_Delete: return "Delete"
        case kVK_ForwardDelete: return "Fwd Del"
        case kVK_Escape: return "Esc"
        case kVK_ANSI_Grave: return "`"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_F13: return "F13"
        case kVK_F14: return "F14"
        case kVK_F15: return "F15"
        case kVK_F16: return "F16"
        case kVK_F17: return "F17"
        case kVK_F18: return "F18"
        case kVK_F19: return "F19"
        case kVK_F20: return "F20"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_CapsLock: return "Caps Lock"
        default: return "Key \(keyCode)"
        }
    }
}
